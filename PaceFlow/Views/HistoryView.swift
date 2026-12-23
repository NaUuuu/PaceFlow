import SwiftUI
import MapKit
import Charts

struct HistoryView: View {
    let store: RunStore
    let healthKit: HealthKitManager

    var body: some View {
        NavigationStack {
            Group {
                if store.runs.isEmpty {
                    ContentUnavailableView(
                        "还没有跑步记录",
                        systemImage: "figure.run",
                        description: Text("在「开跑」页面点击开始，完成运动后记录会出现在这里。")
                    )
                } else {
                    List {
                        ForEach(store.runs) { run in
                            NavigationLink(value: run) {
                                RunRowCard(run: run)
                            }
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                store.deleteRun(id: store.runs[idx].id)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("记录")
            .navigationDestination(for: RunRecord.self) { run in
                RunDetailView(run: run, store: store, healthKit: healthKit)
            }
        }
    }
}

private struct RunRowCard: View {
    let run: RunRecord

    var body: some View {
        HStack(spacing: 14) {
            MiniRouteView(points: run.route)
                .frame(width: 58, height: 58)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Formatters.distanceKm(run.totalDistanceMeters)) km")
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .monospacedDigit()
                    Spacer()
                    Text(Formatters.dateShort(run.startDate))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    Label(Formatters.duration(run.activeDuration), systemImage: "clock")
                    Label(Formatters.pace(run.averagePaceSecondsPerKm), systemImage: "speedometer")
                    if run.syncedToHealthKit {
                        Image(systemName: "heart.fill")
                            .foregroundStyle(.pink)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
        .padding(.vertical, 4)
    }
}

struct MiniRouteView: View {
    let points: [RoutePoint]

    var body: some View {
        Canvas { context, size in
            guard points.count >= 2 else {
                let rect = CGRect(x: size.width * 0.35, y: size.height * 0.35, width: size.width * 0.3, height: size.height * 0.3)
                context.fill(Path(ellipseIn: rect), with: .color(.accentColor.opacity(0.4)))
                return
            }

            let lats = points.map(\.latitude)
            let lons = points.map(\.longitude)
            guard let minLat = lats.min(), let maxLat = lats.max(),
                  let minLon = lons.min(), let maxLon = lons.max() else { return }

            let pad: CGFloat = 8
            let spanLat = max(maxLat - minLat, 0.0002)
            let spanLon = max(maxLon - minLon, 0.0002)
            let w = size.width - pad * 2
            let h = size.height - pad * 2
            let scale = min(w / spanLon, h / spanLat)
            let offsetX = pad + (w - spanLon * scale) / 2
            let offsetY = pad + (h - spanLat * scale) / 2

            var path = Path()
            for (idx, pt) in points.enumerated() {
                let x = offsetX + (pt.longitude - minLon) * scale
                let y = size.height - (offsetY + (pt.latitude - minLat) * scale)
                let cgPt = CGPoint(x: x, y: y)
                if idx == 0 {
                    path.move(to: cgPt)
                } else {
                    path.addLine(to: cgPt)
                }
            }
            context.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
    }
}

struct RunDetailView: View {
    let run: RunRecord
    let store: RunStore
    let healthKit: HealthKitManager

    @State private var isSynced: Bool
    @State private var isSyncing = false
    @State private var syncFeedback: String?

    init(run: RunRecord, store: RunStore, healthKit: HealthKitManager) {
        self.run = run
        self.store = store
        self.healthKit = healthKit
        _isSynced = State(initialValue: run.syncedToHealthKit)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if run.route.count >= 2 {
                    RouteMapCard(points: run.route)
                        .frame(height: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }

                overviewMetricsCard

                runWalkBreakdownCard

                if !run.splits.isEmpty {
                    splitsCard
                }

                healthSyncCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(Formatters.dateShort(run.startDate))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var overviewMetricsCard: some View {
        VStack(spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(Formatters.distanceKm(run.totalDistanceMeters))
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("公里")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                DetailStat(title: "总用时", value: Formatters.duration(run.activeDuration))
                DetailStat(title: "平均配速", value: Formatters.pace(run.averagePaceSecondsPerKm))
                DetailStat(title: "消耗千卡", value: String(format: "%.0f", run.calories))
                DetailStat(title: "总步数", value: run.steps > 0 ? "\(run.steps)" : "--")
                DetailStat(title: "平均步频", value: run.averageCadenceSPM.map { "\(Int($0.rounded())) spm" } ?? "--")
                DetailStat(title: "估算步幅", value: run.averageStrideMeters.map { String(format: "%.2f m", $0) } ?? "--")
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var runWalkBreakdownCard: some View {
        let totalDur = max(1, run.runningDuration + run.walkingDuration)
        let runRatio = run.runningDuration / totalDur

        return VStack(alignment: .leading, spacing: 12) {
            Text("跑步 / 走路分段")
                .font(.headline)

            GeometryReader { geo in
                HStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.accentColor)
                        .frame(width: max(0, geo.size.width * runRatio))
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.teal)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 12)

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("跑步", systemImage: "figure.run")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("\(Formatters.distanceKm(run.runningDistanceMeters)) km · \(Formatters.duration(run.runningDuration))")
                        .font(.caption)
                        .monospacedDigit()
                    Text("配速 \(Formatters.pace(run.runningPaceSecondsPerKm))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Label("走路", systemImage: "figure.walk")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.teal)
                    Text("\(Formatters.distanceKm(run.walkingDistanceMeters)) km · \(Formatters.duration(run.walkingDuration))")
                        .font(.caption)
                        .monospacedDigit()
                    Text("配速 \(Formatters.pace(run.walkingPaceSecondsPerKm))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            if !run.segments.isEmpty {
                Divider()
                VStack(spacing: 6) {
                    ForEach(Array(run.segments.enumerated()), id: \.element.id) { idx, seg in
                        HStack {
                            Image(systemName: seg.kind.symbol)
                                .foregroundStyle(seg.kind == .running ? Color.accentColor : Color.teal)
                                .frame(width: 20)
                            Text("第\(idx + 1)段 · \(seg.kind.title)")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text("\(Formatters.distanceKm(seg.distanceMeters)) km")
                                .font(.caption)
                                .monospacedDigit()
                            Text(Formatters.duration(seg.duration))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 52, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var splitsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("每公里配速")
                .font(.headline)

            Chart(run.splits) { split in
                BarMark(
                    x: .value("公里", "\(split.kilometer)km"),
                    y: .value("配速(分)", split.paceSecondsPerKm / 60.0)
                )
                .foregroundStyle(Color.accentColor.gradient)
                .cornerRadius(6)
            }
            .frame(height: 150)

            VStack(spacing: 8) {
                ForEach(run.splits) { split in
                    HStack {
                        Text("第 \(split.kilometer) 公里")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(Formatters.pace(split.paceSecondsPerKm))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                        Text("累计 \(Formatters.duration(split.cumulativeDuration))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 96, alignment: .trailing)
                    }
                }
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var healthSyncCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    isSynced ? "已导入 Apple 健康" : "导入 Apple 健康",
                    systemImage: isSynced ? "checkmark.circle.fill" : "heart.fill"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSynced ? .green : .pink)

                Spacer()

                if !isSynced {
                    Button {
                        Task {
                            isSyncing = true
                            syncFeedback = nil
                            let result = await healthKit.saveRun(run)
                            switch result {
                            case .success:
                                isSynced = true
                                var updated = run
                                updated.syncedToHealthKit = true
                                store.updateRun(updated)
                                syncFeedback = "已成功导入里程、时长、卡路里与真实路线。"
                            case .failure(let error):
                                syncFeedback = error.localizedDescription
                            }
                            isSyncing = false
                        }
                    } label: {
                        if isSyncing {
                            ProgressView()
                        } else {
                            Text("立即导入")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.pink)
                }
            }

            if let syncFeedback {
                Text(syncFeedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct DetailStat: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.headline, design: .rounded).weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PolylineChunk: Identifiable {
    let id = UUID()
    let kind: MotionKind
    let coordinates: [CLLocationCoordinate2D]
}

private struct RouteMapCard: View {
    let points: [RoutePoint]

    private var chunks: [PolylineChunk] {
        guard !points.isEmpty else { return [] }
        var result: [PolylineChunk] = []
        var currentKind = points[0].motionKind
        var coords: [CLLocationCoordinate2D] = [CoordinateTransform.displayCoordinate(from: points[0].coordinate)]

        for pt in points.dropFirst() {
            let displayCoord = CoordinateTransform.displayCoordinate(from: pt.coordinate)
            if pt.motionKind == currentKind {
                coords.append(displayCoord)
            } else {
                coords.append(displayCoord)
                result.append(PolylineChunk(kind: currentKind, coordinates: coords))
                currentKind = pt.motionKind
                coords = [displayCoord]
            }
        }
        if coords.count >= 2 {
            result.append(PolylineChunk(kind: currentKind, coordinates: coords))
        }
        return result
    }

    private var mapRegion: MKCoordinateRegion {
        let coords = points.map { CoordinateTransform.displayCoordinate(from: $0.coordinate) }
        let lats = coords.map(\.latitude)
        let lons = coords.map(\.longitude)
        let minLat = lats.min() ?? 39.9
        let maxLat = lats.max() ?? 39.9
        let minLon = lons.min() ?? 116.4
        let maxLon = lons.max() ?? 116.4

        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: max((maxLat - minLat) * 1.4, 0.004),
            longitudeDelta: max((maxLon - minLon) * 1.4, 0.004)
        )
        return MKCoordinateRegion(center: center, span: span)
    }

    var body: some View {
        Map(initialPosition: .region(mapRegion)) {
            ForEach(chunks) { chunk in
                MapPolyline(coordinates: chunk.coordinates)
                    .stroke(chunk.kind == .running ? Color.accentColor : Color.teal, lineWidth: 5)
            }
            if let first = points.first {
                Annotation("起点", coordinate: CoordinateTransform.displayCoordinate(from: first.coordinate)) {
                    Circle().fill(.green).frame(width: 12, height: 12)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
            if let last = points.last {
                Annotation("终点", coordinate: CoordinateTransform.displayCoordinate(from: last.coordinate)) {
                    Circle().fill(.red).frame(width: 12, height: 12)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
        }
        .mapStyle(.standard(elevation: .flat))
    }
}
