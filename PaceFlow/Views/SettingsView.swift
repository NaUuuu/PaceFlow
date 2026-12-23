import SwiftUI

struct SettingsView: View {
    @Bindable var store: RunStore
    let announcer: VoiceAnnouncer
    let healthKit: HealthKitManager

    @Environment(\.dismiss) private var dismiss
    @State private var healthStatusText = ""
    @State private var isRequestingHealth = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("每公里语音播报", isOn: $store.settings.voiceEnabled)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("播报音量")
                            Spacer()
                            Text("\(Int((store.settings.voiceVolume * 100).rounded()))%")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $store.settings.voiceVolume, in: 0.1...1.0, step: 0.05)
                    }
                    .disabled(!store.settings.voiceEnabled)

                    Button {
                        announcer.speakSample(volume: store.settings.voiceVolume)
                    } label: {
                        Label("试听播报（不压低背景音乐）", systemImage: "waveform.circle.fill")
                    }
                } header: {
                    Text("语音播报")
                } footer: {
                    Text("采用混合音频会话，播报时不会压低 Apple Music、QQ音乐、网易云音乐等背景音乐音量；滑块仅独立调节播报人声大小。")
                }

                Section {
                    HStack {
                        Text("体重（用于卡路里估算）")
                        Spacer()
                        Text("\(Int(store.settings.bodyWeightKg)) kg")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $store.settings.bodyWeightKg, in: 35...130, step: 1)
                } header: {
                    Text("身体参数")
                }

                Section {
                    Toggle("结束跑步自动导入 Apple 健康", isOn: $store.settings.autoSyncHealthKit)

                    HStack {
                        Text("当前授权状态")
                        Spacer()
                        Text(healthStatusText)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        Task {
                            isRequestingHealth = true
                            let result = await healthKit.requestAuthorization()
                            switch result {
                            case .authorized:
                                healthStatusText = "已授权写入"
                            case .denied(let msg), .unavailable(let msg):
                                healthStatusText = msg
                            case .idle:
                                healthStatusText = healthKit.currentAuthorizationSummary()
                            }
                            isRequestingHealth = false
                        }
                    } label: {
                        if isRequestingHealth {
                            ProgressView()
                        } else {
                            Label("授权 / 检查 Apple 健康", systemImage: "heart.fill")
                        }
                    }
                } header: {
                    Text("Apple 健康")
                } footer: {
                    Text("导入里程、时长、卡路里及真实 WGS-84 跑步路线。若未授权或签名受限，数据仍会安全保存在本地。")
                }

                Section {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text(appVersionLabel)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("关于 PaceFlow")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                healthStatusText = healthKit.currentAuthorizationSummary()
            }
        }
    }

    private var appVersionLabel: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "v\(short) (\(build))"
    }
}
