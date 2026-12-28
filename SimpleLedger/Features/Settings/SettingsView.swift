import SwiftUI

/// Settings home: grouped rows for location, language, AI transcription, payment
/// habits, daily notifications and about. Provider/key/model editing lives on its own page.
struct SettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isBeta) private var isBeta
    @State private var settings = AISettings.live()

    var body: some View {
        PageForm(isMenu: true) {
            InterfaceSettingsSection()
            if isBeta {
                Section {
                    LocationSettingsRow()
                    LanguageSettingsRow()
                } header: {
                    Text("通用")
                } footer: {
                    Text("记账时默认用当地币种。语言跟随 iPhone，也可以在系统设置里单独选。").pageNote()
                }
            } else {
                LocationSettingsSection()
                LanguageSettingsSection()
            }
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
                    LabeledContent("API Key", value: settings.hasSavedKey ? String(localized: "已保存") : String(localized: "未配置"))
                }
                .accessibilityIdentifier("openAIKeyLink")
                NavigationLink {
                    AIKeySettingsView(settings: settings)
                } label: {
                    // 3.3: the AI page preselects a default model; until it is saved, say so.
                    LabeledContent("模型", value: settings.savedModel ?? String(localized: "未保存"))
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
                        .betaLink()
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
                Text("记账文本会发送给所选服务商（\((settings.savedProvider ?? settings.selectedProvider).displayName)）。API Key 保存在 iPhone 钥匙串中；仅在历史记录中轻点“AI 转录”时发送所选原文，测试连接不发送原文、交易或余额。").pageNote()
            }
            PaymentHabitSettingsSection()
            DailyNotificationSummarySection()
            TransportReminderSettingsSection()
            DataSettingsSection()
            AboutSettingsSection()
        }
        .navigationTitle("设置")
        .pageTitleMode()
        .onAppear { settings.refreshKeyStatus() }
        .onDisappear { settings.leaveScreen() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { settings.leaveScreen() } else { settings.refreshKeyStatus() }
        }
    }
}

/// Provider, region / base URL, model and API key editing. Each provider keeps
/// its own model and key.
struct AIKeySettingsView: View {
    static func providerNote(_ provider: AIProvider) -> String {
        switch provider {
        case .qwen: String(localized: "\n通义千问：在阿里云百炼控制台所选地域创建 API Key 即可，无需业务空间 ID；API Key 只能在创建它的地域使用，切换地域后请填写该地域的 API Key。思考模式默认关闭。")
        case .custom: String(localized: "\n自定义：填写服务商提供的 OpenAI 兼容地址（通常以 /v1 结尾）、模型名和 API Key，例如 Kimi、智谱 GLM、豆包。")
        default: ""
        }
    }

    @Bindable var settings: AISettings
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isBeta) private var isBeta
    @State var confirmsRemoval = false
    enum Field: Hashable { case key, model, baseURL }
    @FocusState var focus: Field?

    var body: some View {
        PageForm {
            if isBeta { betaSections } else { classicSections }
        }
        .navigationTitle("AI 服务")
        .innerTitleMode()
        .toolbar {
            if isBeta {
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        focus = nil
                        settings.save()
                    }
                    .fontWeight(.semibold)
                    .buttonStyle(.glassProminent)
                    .betaAction()
                    .disabled(settings.isTesting)
                    .accessibilityIdentifier("openAISettingsSave")
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focus = nil }
                    .accessibilityIdentifier("keyboardDone")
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

    @ViewBuilder
    private var classicSections: some View {
        Section {
            Picker("服务商", selection: $settings.selectedProvider) {
                ForEach(AIProvider.allCases) { provider in
                    Text(verbatim: provider.displayName).tag(provider)
                }
            }
            .accessibilityIdentifier("aiProviderPicker")
            .disabled(settings.isTesting)
            if !settings.regions.isEmpty {
                Picker("地域", selection: $settings.regionInput) {
                    ForEach(settings.regions) { region in
                        Text(verbatim: region.name).tag(region.id)
                    }
                }
                .accessibilityIdentifier("aiRegionPicker")
                .disabled(settings.isTesting)
            }
            if settings.selectedProvider == .custom {
                LabeledContent("Base URL") {
                    TextField("https://api.example.com/v1", text: $settings.baseURLInput)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .focused($focus, equals: .baseURL)
                        .accessibilityIdentifier("aiBaseURLInput")
                        .disabled(settings.isTesting)
                }
            }
            if !settings.modelChoices.isEmpty {
                Picker("模型", selection: $settings.modelPickerSelection) {
                    ForEach(settings.modelChoices, id: \.self) { model in
                        Text(verbatim: model == settings.selectedProvider.defaultModel ? String(localized: "\(model)（默认）") : model)
                            .tag(model)
                    }
                    Text("自定义模型名").tag(AISettings.customModelTag)
                }
                .accessibilityIdentifier("openAIModelPicker")
                .disabled(settings.isTesting)
            }
            if settings.modelChoices.isEmpty || settings.usesCustomModel {
                LabeledContent("模型名") {
                    TextField(settings.selectedProvider.defaultModel.isEmpty ? String(localized: "例如 kimi-k2.6") : settings.selectedProvider.defaultModel,
                              text: $settings.modelInput)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .focused($focus, equals: .model)
                        .accessibilityIdentifier("openAIModelInput")
                        .disabled(settings.isTesting)
                }
            }
            if !settings.selectedProvider.defaultModel.isEmpty,
               settings.modelInput != settings.selectedProvider.defaultModel {
                Button("恢复默认模型（\(settings.selectedProvider.defaultModel)）") {
                    settings.resetModelToDefault()
                }
                .accessibilityIdentifier("openAIModelReset")
                .disabled(settings.isTesting)
            }
            LabeledContent("API Key", value: settings.hasSavedKey ? String(localized: "已保存") : String(localized: "未配置"))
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
            Text(String(localized: "记账文本会发送给所选服务商。各服务商的模型和 API Key 分别保存，已保存的 API Key 不会显示；留空则保留原有 API Key，更换设备后需重新配置。模型可从列表选择，或选“自定义模型名”按服务商官网填写，改好后轻点“保存设置”。")
                 + Self.providerNote(settings.selectedProvider)).pageNote()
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
            Text(settings.selectedProvider.profile.style == .chatCompletions
                 ? "仅在轻点“测试连接”时连接 \(settings.selectedProvider.displayName)，发送一个极短的“ping”检查密钥、模型名和余额（会产生极少量费用），不发送原文、交易或余额。保存记录始终只写入本机。"
                 : "仅在轻点“测试连接”时连接 \(settings.selectedProvider.displayName)，检查密钥与所选模型的访问权限，不发送原文、交易或余额。保存记录始终只写入本机。").pageNote()
        }

        if settings.hasSavedKey {
            Section {
                Button("移除 API Key", role: .destructive) { confirmsRemoval = true }
                    .accessibilityIdentifier("openAIKeyRemove")
                    .disabled(settings.isTesting)
            }
        }
    }
}
