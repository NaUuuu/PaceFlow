import Foundation
import Observation

@MainActor
@Observable
final class RunStore {
    private(set) var runs: [RunRecord] = []
    var settings: UserSettings {
        didSet { saveSettings() }
    }
    var pendingDraft: ActiveRunDraft?

    private let runsURL: URL
    private let draftURL: URL
    private let settingsKey = "paceflow.user.settings.v1"

    init() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        runsURL = dir.appendingPathComponent("runs_v1.json")
        draftURL = dir.appendingPathComponent("active_run_draft.json")

        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(UserSettings.self, from: data) {
            settings = decoded
        } else {
            settings = UserSettings()
        }

        loadRuns()
        loadDraft()
    }

    func addRun(_ run: RunRecord) {
        runs.insert(run, at: 0)
        runs.sort { $0.startDate > $1.startDate }
        saveRuns()
    }

    func updateRun(_ run: RunRecord) {
        if let idx = runs.firstIndex(where: { $0.id == run.id }) {
            runs[idx] = run
            saveRuns()
        }
    }

    func deleteRun(id: UUID) {
        runs.removeAll { $0.id == id }
        saveRuns()
    }

    func saveDraft(_ draft: ActiveRunDraft) {
        pendingDraft = draft
        if let data = try? JSONEncoder().encode(draft) {
            try? data.write(to: draftURL, options: .atomic)
        }
    }

    func clearDraft() {
        pendingDraft = nil
        try? FileManager.default.removeItem(at: draftURL)
    }

    func recoverDraftAsRun() -> RunRecord? {
        guard let draft = pendingDraft else { return nil }
        let record = RunRecord(
            startDate: draft.startDate,
            endDate: draft.lastUpdated,
            activeDuration: draft.activeDuration,
            totalDistanceMeters: draft.totalDistanceMeters,
            calories: draft.calories,
            steps: draft.steps,
            route: draft.route,
            segments: draft.segments,
            splits: draft.splits,
            syncedToHealthKit: false
        )
        addRun(record)
        clearDraft()
        return record
    }

    func summary(in interval: DateInterval, title: String) -> PeriodSummary {
        let matched = runs.filter { interval.contains($0.startDate) }
        return PeriodSummary(
            title: title,
            runCount: matched.count,
            distanceMeters: matched.reduce(0) { $0 + $1.totalDistanceMeters },
            duration: matched.reduce(0) { $0 + $1.activeDuration },
            calories: matched.reduce(0) { $0 + $1.calories }
        )
    }

    private func loadRuns() {
        guard let data = try? Data(contentsOf: runsURL),
              let decoded = try? JSONDecoder().decode([RunRecord].self, from: data) else {
            runs = []
            return
        }
        runs = decoded.sorted { $0.startDate > $1.startDate }
    }

    private func saveRuns() {
        if let data = try? JSONEncoder().encode(runs) {
            try? data.write(to: runsURL, options: .atomic)
        }
    }

    private func loadDraft() {
        guard let data = try? Data(contentsOf: draftURL),
              let decoded = try? JSONDecoder().decode(ActiveRunDraft.self, from: data),
              decoded.activeDuration >= 10 || decoded.totalDistanceMeters >= 20 else {
            pendingDraft = nil
            return
        }
        pendingDraft = decoded
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }
}
