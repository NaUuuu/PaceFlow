import SwiftUI

@main
struct PaceFlowApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @State private var store: RunStore
    @State private var tracker: RunTracker
    @State private var selectedTab: Int = 0
    @State private var finishedRunToShow: RunRecord?
    @State private var showDraftAlert = false

    init() {
        let runStore = RunStore()
        let announcer = VoiceAnnouncer()
        let healthKit = HealthKitManager()
        _store = State(initialValue: runStore)
        _tracker = State(initialValue: RunTracker(store: runStore, announcer: announcer, healthKit: healthKit))
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                RunView(store: store, tracker: tracker) { saved in
                    finishedRunToShow = saved
                }
                .tabItem {
                    Label("开跑", systemImage: "figure.run")
                }
                .tag(0)

                HistoryView(store: store, healthKit: tracker.healthKit)
                    .tabItem {
                        Label("记录", systemImage: "list.bullet.rectangle.portrait")
                    }
                    .tag(1)

                StatsView(store: store)
                    .tabItem {
                        Label("统计", systemImage: "chart.bar.fill")
                    }
                    .tag(2)
            }
            .onAppear {
                if store.pendingDraft != nil && tracker.state == .idle {
                    showDraftAlert = true
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background || newPhase == .inactive {
                    tracker.persistDraftIfNeeded(force: true)
                }
            }
            .sheet(item: $finishedRunToShow) { run in
                NavigationStack {
                    RunDetailView(run: run, store: store, healthKit: tracker.healthKit)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") {
                                    finishedRunToShow = nil
                                }
                                .fontWeight(.semibold)
                            }
                        }
                }
            }
            .alert("发现未完成的跑步记录", isPresented: $showDraftAlert) {
                Button("保存为记录") {
                    if let recovered = store.recoverDraftAsRun() {
                        finishedRunToShow = recovered
                    }
                }
                Button("丢弃", role: .destructive) {
                    store.clearDraft()
                }
            } message: {
                if let draft = store.pendingDraft {
                    Text("上次异常退出前已记录 \(Formatters.distanceKm(draft.totalDistanceMeters)) 公里（用时 \(Formatters.duration(draft.activeDuration))），是否恢复保存？")
                }
            }
        }
    }
}
