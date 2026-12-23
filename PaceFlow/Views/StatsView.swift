import SwiftUI
import Charts

private enum ComparisonPeriod: String, CaseIterable, Identifiable {
    case week = "本周 vs 上周"
    case month = "本月 vs 上月"
    var id: String { rawValue }
}

struct StatsView: View {
    let store: RunStore
    @State private var selectedPeriod: ComparisonPeriod = .week

    private var calendar: Calendar {
        var cal = Calendar.current
        cal.firstWeekday = 2 // Monday start for China users
        return cal
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    overallSummaryCard
                    dailyComparisonCard
                    periodComparisonCard
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("统计")
        }
    }

    private var overallSummaryCard: some View {
        let totalDist = store.runs.reduce(0) { $0 + $1.totalDistanceMeters }
        let totalDur = store.runs.reduce(0) { $0 + $1.activeDuration }
        let totalCal = store.runs.reduce(0) { $0 + $1.calories }

        return VStack(alignment: .leading, spacing: 12) {
            Text("累计总览")
                .font(.headline)

            HStack(spacing: 12) {
                SummaryPill(title: "总里程", value: "\(Formatters.distanceKm(totalDist)) km")
                SummaryPill(title: "总次数", value: "\(store.runs.count) 次")
                SummaryPill(title: "总消耗", value: "\(Int(totalCal.rounded())) kcal")
            }

            HStack {
                Text("累计时长：\(Formatters.duration(totalDur))")
                Spacer()
                let avgPace = (totalDist >= 10 && totalDur > 0) ? totalDur / (totalDist / 1000.0) : nil
                Text("总平均配速：\(Formatters.pace(avgPace))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var dailyComparisonCard: some View {
        let todayStart = calendar.startOfDay(for: Date())
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? Date()
        let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart

        let today = store.summary(in: DateInterval(start: todayStart, end: tomorrowStart), title: "今日")
        let yesterday = store.summary(in: DateInterval(start: yesterdayStart, end: todayStart), title: "昨日")

        return ComparisonCard(
            header: "每日对比",
            subtitle: "今日 vs 昨日",
            current: today,
            previous: yesterday
        )
    }

    private var periodComparisonCard: some View {
        let now = Date()
        let (curr, prev): (PeriodSummary, PeriodSummary) = {
            switch selectedPeriod {
            case .week:
                let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now) ?? DateInterval(start: now, duration: 86400 * 7)
                let lastWeekStart = calendar.date(byAdding: .weekOfYear, value: -1, to: thisWeek.start) ?? thisWeek.start
                let lastWeek = DateInterval(start: lastWeekStart, end: thisWeek.start)
                return (
                    store.summary(in: thisWeek, title: "本周"),
                    store.summary(in: lastWeek, title: "上周")
                )
            case .month:
                let thisMonth = calendar.dateInterval(of: .month, for: now) ?? DateInterval(start: now, duration: 86400 * 30)
                let lastMonthStart = calendar.date(byAdding: .month, value: -1, to: thisMonth.start) ?? thisMonth.start
                let lastMonth = DateInterval(start: lastMonthStart, end: thisMonth.start)
                return (
                    store.summary(in: thisMonth, title: "本月"),
                    store.summary(in: lastMonth, title: "上月")
                )
            }
        }()

        return VStack(spacing: 12) {
            Picker("对比周期", selection: $selectedPeriod) {
                ForEach(ComparisonPeriod.allCases) { p in
                    Text(p.rawValue).tag(p)
                }
            }
            .pickerStyle(.segmented)

            ComparisonCard(
                header: "定期对比",
                subtitle: selectedPeriod.rawValue,
                current: curr,
                previous: prev
            )
        }
    }
}

private struct ComparisonCard: View {
    let header: String
    let subtitle: String
    let current: PeriodSummary
    let previous: PeriodSummary

    var body: some View {
        let distDiff = current.distanceKm - previous.distanceKm

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(header).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                DeltaBadge(diffKm: distDiff)
            }

            Chart {
                BarMark(
                    x: .value("周期", previous.title),
                    y: .value("里程(km)", previous.distanceKm)
                )
                .foregroundStyle(Color.secondary.opacity(0.45))
                .cornerRadius(8)

                BarMark(
                    x: .value("周期", current.title),
                    y: .value("里程(km)", current.distanceKm)
                )
                .foregroundStyle(Color.accentColor.gradient)
                .cornerRadius(8)
            }
            .frame(height: 120)

            HStack(spacing: 12) {
                ComparisonColumn(summary: current, highlight: true)
                Divider().frame(height: 68)
                ComparisonColumn(summary: previous, highlight: false)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct ComparisonColumn: View {
    let summary: PeriodSummary
    let highlight: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(summary.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(highlight ? Color.accentColor : .secondary)
            Text("\(Formatters.distanceKm(summary.distanceMeters)) km")
                .font(.system(.title3, design: .rounded).weight(.bold))
                .monospacedDigit()
            Text("\(summary.runCount)次 · \(Formatters.duration(summary.duration))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Text("配速 \(Formatters.pace(summary.averagePaceSecondsPerKm)) · \(Int(summary.calories.rounded())) kcal")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DeltaBadge: View {
    let diffKm: Double

    var body: some View {
        let sign = diffKm >= 0 ? "+" : ""
        let color: Color = diffKm > 0.01 ? .green : (diffKm < -0.01 ? .orange : .secondary)
        Text("\(sign)\(String(format: "%.2f", diffKm)) km")
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color.opacity(0.14), in: Capsule())
    }
}

private struct SummaryPill: View {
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
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
