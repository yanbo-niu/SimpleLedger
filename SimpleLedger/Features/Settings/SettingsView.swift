import SwiftUI

/// Settings home: grouped rows for AI transcription, payment habits, daily
/// notifications and about. Provider/key/model editing lives on its own page.
struct SettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = AISettings.live()

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    AIKeySettingsView(settings: settings)
                } label: {
                    LabeledContent("AI 服务", value: (settings.savedProvider ?? settings.selectedProvider).displayName)
                }
                .accessibilityIdentifier("aiProviderLink")
                NavigationLink {
                    AIKeySettingsView(settings: settings)
                } label: {
                    LabeledContent("API Key", value: settings.hasSavedKey ? "已保存" : "未配置")
                }
                .accessibilityIdentifier("openAIKeyLink")
                NavigationLink {
                    AIKeySettingsView(settings: settings)
                } label: {
                    LabeledContent("模型", value: settings.savedModel ?? "未配置")
                }
                .accessibilityIdentifier("openAIModelLink")
                if settings.isTesting {
                    HStack {
                        ProgressView()
                        Text("正在测试连接…")
                        Spacer()
                        Button("取消测试") { settings.cancelTest() }
                            .buttonStyle(.borderless)
                    }
                } else {
                    Button("测试连接") { settings.testConnection() }
                        .accessibilityIdentifier("openAIConnectionTest")
                }
                if let message = settings.message {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(settings.messageIsError ? Color.red : Color.green)
                        .accessibilityIdentifier("openAISettingsMessage")
                }
            } header: {
                Text("AI 转录")
            } footer: {
                Text("记账文本会发送给所选服务商（\((settings.savedProvider ?? settings.selectedProvider).displayName)）。API Key 保存在 iPhone 钥匙串中；仅在历史记录中轻点“AI 转录”时发送所选原文，测试连接不发送原文、交易或余额。")
            }
            PaymentHabitSettingsSection()
            DailyNotificationSummarySection()
            AboutSettingsSection()
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.large)
        .onAppear { settings.refreshKeyStatus() }
        .onDisappear { settings.leaveScreen() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { settings.leaveScreen() } else { settings.refreshKeyStatus() }
        }
    }
}

/// Provider, API key and model editing. Each provider keeps its own key.
struct AIKeySettingsView: View {
    @Bindable var settings: AISettings
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmsRemoval = false
    private enum Field: Hashable { case key, model }
    @FocusState private var focus: Field?

    var body: some View {
        Form {
            Section {
                Picker("服务商", selection: $settings.selectedProvider) {
                    ForEach(AIProvider.allCases) { provider in
                        Text(verbatim: provider.displayName).tag(provider)
                    }
                }
                .accessibilityIdentifier("aiProviderPicker")
                .disabled(settings.isTesting)
                if settings.modelChoices.isEmpty {
                    LabeledContent("模型名") {
                        TextField(settings.selectedProvider.defaultModel, text: $settings.modelInput)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.asciiCapable)
                            .focused($focus, equals: .model)
                            .accessibilityIdentifier("openAIModelInput")
                            .disabled(settings.isTesting)
                    }
                } else {
                    Picker("模型", selection: $settings.modelInput) {
                        ForEach(settings.modelChoices, id: \.self) { model in
                            Text(verbatim: model == settings.selectedProvider.defaultModel ? "\(model)（默认）" : model)
                                .tag(model)
                        }
                    }
                    .accessibilityIdentifier("openAIModelPicker")
                    .disabled(settings.isTesting)
                }
                if settings.modelChoices.isEmpty, settings.modelInput != settings.selectedProvider.defaultModel {
                    Button("恢复默认模型（\(settings.selectedProvider.defaultModel)）") {
                        settings.resetModelToDefault()
                    }
                    .accessibilityIdentifier("openAIModelReset")
                    .disabled(settings.isTesting)
                }
                LabeledContent("API Key", value: settings.hasSavedKey ? "已保存" : "未配置")
                    .accessibilityIdentifier("openAIKeyStatus")
                SecureField(settings.hasSavedKey ? "输入新的 API Key 以替换" : "输入 \(settings.selectedProvider.displayName) API Key",
                            text: $settings.keyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .privacySensitive()
                    .focused($focus, equals: .key)
                    .accessibilityIdentifier("openAIKeyInput")
                    .disabled(settings.isTesting)
                Button("保存设置") {
                    focus = nil
                    settings.save()
                }
                .accessibilityIdentifier("openAISettingsSave")
                .disabled(settings.isTesting)
            } header: {
                Text("AI 服务")
            } footer: {
                Text("记账文本会发送给所选服务商。各服务商的 API Key 分别保存在本机钥匙串中，已保存的 API Key 不会显示；留空则保留原有 API Key，更换设备后需重新配置。"
                     + (settings.modelChoices.isEmpty ? "模型名可按服务商官网修改。" : "模型从列表中选择，选好后轻点“保存设置”。"))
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
                        focus = nil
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
                Text(settings.selectedProvider == .deepSeek
                     ? "仅在轻点“测试连接”时连接 DeepSeek，发送一个极短的“ping”检查密钥、模型名和余额（会产生极少量费用），不发送原文、交易或余额。保存记录始终只写入本机。"
                     : "仅在轻点“测试连接”时连接 \(settings.selectedProvider.displayName)，检查密钥与所选模型的访问权限，不发送原文、交易或余额。保存记录始终只写入本机。")
            }

            if settings.hasSavedKey {
                Section {
                    Button("移除 API Key", role: .destructive) { confirmsRemoval = true }
                        .accessibilityIdentifier("openAIKeyRemove")
                        .disabled(settings.isTesting)
                }
            }
        }
        .navigationTitle("AI 服务")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focus = nil }
            }
        }
        .confirmationDialog("移除本机保存的 API Key？", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("移除", role: .destructive) { settings.removeKey() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("原文、账本和账户均保留，之后可重新配置 API Key。")
        }
        .onDisappear { settings.leaveScreen() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                focus = nil
                settings.leaveScreen()
            } else {
                settings.refreshKeyStatus()
            }
        }
    }
}
