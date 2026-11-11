import SwiftUI

struct OpenAISettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = OpenAISettings.live()
    @State private var confirmsRemoval = false
    @FocusState private var keyFocused: Bool

    var body: some View {
        Form {
            Section {
                NavigationLink("每日提醒") { DailyNotificationSettingsView() }
                    .accessibilityIdentifier("dailyNotificationSettingsLink")
            }
            Section {
                LabeledContent("API Key", value: settings.hasSavedKey ? "已安全保存" : "未配置")
                    .accessibilityIdentifier("openAIKeyStatus")
                SecureField(settings.hasSavedKey ? "输入新密钥以替换" : "输入 OpenAI API Key",
                            text: $settings.keyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .privacySensitive()
                    .focused($keyFocused)
                    .accessibilityIdentifier("openAIKeyInput")
                    .disabled(settings.isTesting)
                Picker("模型 ID", selection: $settings.selectedModel) {
                    ForEach(SupportedOpenAIModel.allCases) { model in
                        Text(verbatim: model.rawValue).tag(model)
                    }
                }
                .accessibilityIdentifier("openAIModelPicker")
                .disabled(settings.isTesting)
                Button("保存设置") {
                    keyFocused = false
                    settings.save()
                }
                .accessibilityIdentifier("openAISettingsSave")
                .disabled(settings.isTesting)
            } header: {
                Text("OpenAI API")
            } footer: {
                Text("密钥仅存于本机 Keychain，不显示已保存的密钥。留空保留原密钥；更换设备后需重新配置。")
            }

            Section {
                if settings.isTesting {
                    HStack {
                        ProgressView()
                        Text("正在测试连接…")
                    }
                    Button("取消测试") { settings.cancelTest() }
                } else {
                    Button("测试连接") {
                        keyFocused = false
                        settings.testConnection()
                    }
                    .accessibilityIdentifier("openAIConnectionTest")
                }
                if let message = settings.message {
                    Text(message)
                        .foregroundStyle(settings.messageIsError ? Color.red : Color.secondary)
                        .accessibilityIdentifier("openAISettingsMessage")
                }
            } footer: {
                Text("仅在点击测试时连接 OpenAI，检查密钥与所选模型的访问权限，不发送原文、交易或余额。保存记录始终只写入本机。")
            }

            if settings.hasSavedKey {
                Section {
                    Button("移除 API Key", role: .destructive) { confirmsRemoval = true }
                        .accessibilityIdentifier("openAIKeyRemove")
                        .disabled(settings.isTesting)
                }
            }
            PaymentHabitSettingsSection()
            AboutSettingsSection()
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { keyFocused = false }
            }
        }
        .confirmationDialog("移除本机保存的 API Key？", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("移除密钥", role: .destructive) { settings.removeKey() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("原文、账本和账户均保留，以后可重新配置密钥。")
        }
        .onDisappear { settings.leaveScreen() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                keyFocused = false
                settings.leaveScreen()
            } else {
                settings.refreshKeyStatus()
            }
        }
    }
}
