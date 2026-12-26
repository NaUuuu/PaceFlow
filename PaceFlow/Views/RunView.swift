import SwiftUI
import CoreLocation

struct RunView: View {
    @Bindable var store: RunStore
    let tracker: RunTracker
    let onRunFinished: (RunRecord) -> Void

    @State private var showSettings = false
    @State private var isFinishing = false
    @State private var holdProgress: CGFloat = 0
    @State private var holdTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundGradient.ignoresSafeArea()

                VStack(spacing: 18) {
                    headerStatusRow

                    if let banner = tracker.statusBanner {
                        Text(banner)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                    }

                    Spacer(minLength: 4)

                    heroDistanceCard

                    metricsGrid

                    if tracker.state != .idle {
                        runWalkLiveCard
                    }

                    Spacer(minLength: 8)

                    bottomControls
                        .padding(.bottom, 12)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
            }
            .navigationTitle("PaceFlow")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("设置")
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(store: store, announcer: tracker.announcer, healthKit: tracker.healthKit)
            }
        }
    }

    private var backgroundGradient: some View {
        LinearGradient(
            colors: [
                Color(.systemGroupedBackground),
                tracker.state == .running
                    ? Color.accentColor.opacity(0.08)
                    : Color(.secondarySystemGroupedBackground)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var headerStatusRow: some View {
        HStack {
            gpsBadge
            Spacer()
            if tracker.state != .idle {
                HStack(spacing: 6) {
                    Image(systemName: tracker.currentMotionKind.symbol)
                    Text(tracker.state == .paused ? "已暂停" : tracker.currentMotionKind.title)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(motionColor(tracker.currentMotionKind))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
            } else {
                HStack(spacing: 5) {
                    Image(systemName: store.settings.voiceEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    Text(store.settings.voiceEnabled ? "每公里播报" : "播报已关")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
            }
        }
    }

    private var gpsBadge: some View {
        let (label, color): (String, Color) = {
            switch tracker.locationAuthStatus {
            case .denied, .restricted:
                return ("定位未授权", .red)
            default:
                guard let acc = tracker.gpsAccuracy else {
                    return ("GPS 就绪", .secondary)
                }
                if acc <= 12 { return ("GPS 极佳", .green) }
                if acc <= 25 { return ("GPS 良好", .orange) }
                return ("GPS 弱信号", .red)
            }
        }()

        return HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var heroDistanceCard: some View {
        VStack(spacing: 6) {
            Text(Formatters.distanceKm(tracker.totalDistanceMeters))
                .font(.system(size: 74, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text("公里")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var metricsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            MetricTile(title: "用时", value: Formatters.duration(tracker.activeDuration))
            MetricTile(
                title: tracker.state == .running ? "实时配速" : "平均配速",
                value: Formatters.pace(tracker.state == .running ? (tracker.currentPaceSecondsPerKm ?? tracker.averagePaceSecondsPerKm) : tracker.averagePaceSecondsPerKm)
            )
            MetricTile(title: "平均配速", value: Formatters.pace(tracker.averagePaceSecondsPerKm))
            MetricTile(title: "千卡", value: String(format: "%.0f", tracker.calories))
            MetricTile(
                title: "步频",
                value: tracker.currentCadenceSPM.map { "\(Int($0.rounded()))" } ?? "--"
            )
            MetricTile(
                title: "步幅(m)",
                value: tracker.strideLengthMeters.map { String(format: "%.2f", $0) } ?? "--"
            )
        }
    }

    private func motionColor(_ kind: MotionKind) -> Color {
        switch kind {
        case .running: return .accentColor
        case .walking: return .teal
        case .stationary: return .indigo
        }
    }

    private var runWalkLiveCard: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Label("跑步", systemImage: "figure.run")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text("\(Formatters.distanceKm(tracker.runningDistanceMeters)) km")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                Text(Formatters.duration(tracker.runningDuration))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider().frame(height: 36)

            VStack(alignment: .leading, spacing: 3) {
                Label("走路", systemImage: "figure.walk")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.teal)
                Text("\(Formatters.distanceKm(tracker.walkingDistanceMeters)) km")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                Text(Formatters.duration(tracker.walkingDuration))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider().frame(height: 36)

            VStack(alignment: .leading, spacing: 3) {
                Label("停留", systemImage: "figure.stand")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.indigo)
                Text(Formatters.duration(tracker.stationaryDuration))
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                Text("未移动")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private var bottomControls: some View {
        if tracker.state == .idle {
            Button {
                tracker.startRun()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.fill")
                        .font(.title3)
                    Text("开始跑步")
                        .font(.title3.weight(.bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 62)
                .background(Color.accentColor.gradient, in: Capsule())
                .shadow(color: Color.accentColor.opacity(0.35), radius: 14, y: 6)
            }
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 22) {
                Button {
                    if tracker.state == .running {
                        tracker.pauseRun()
                    } else {
                        tracker.resumeRun()
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tracker.state == .running ? "pause.fill" : "play.fill")
                            .font(.title2.weight(.bold))
                        Text(tracker.state == .running ? "暂停" : "继续")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 96, height: 96)
                    .background(
                        (tracker.state == .running ? Color.orange : Color.green).gradient,
                        in: Circle()
                    )
                    .shadow(radius: 8, y: 4)
                }
                .buttonStyle(.plain)

                longPressFinishButton
            }
        }
    }

    private var longPressFinishButton: some View {
        ZStack {
            Circle()
                .fill(Color.red.gradient)
                .frame(width: 96, height: 96)
            Circle()
                .trim(from: 0, to: holdProgress)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 88, height: 88)
            VStack(spacing: 4) {
                Image(systemName: "stop.fill")
                    .font(.title2.weight(.bold))
                Text(isFinishing ? "保存中" : "长按结束")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
        }
        .shadow(radius: 8, y: 4)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !isFinishing, holdTask == nil else { return }
                    holdTask = Task { @MainActor in
                        let steps = 30
                        for i in 1...steps {
                            if Task.isCancelled { return }
                            holdProgress = CGFloat(i) / CGFloat(steps)
                            try? await Task.sleep(for: .milliseconds(50))
                        }
                        guard !Task.isCancelled else { return }
                        isFinishing = true
                        holdProgress = 0
                        holdTask = nil
                        if let record = await tracker.finishRun() {
                            onRunFinished(record)
                        }
                        isFinishing = false
                    }
                }
                .onEnded { _ in
                    holdTask?.cancel()
                    holdTask = nil
                    withAnimation(.easeOut(duration: 0.2)) {
                        holdProgress = 0
                    }
                }
        )
    }
}

private struct MetricTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
