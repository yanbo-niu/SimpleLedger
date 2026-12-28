import SwiftUI

/// AI 服务 in Beta 版 (screen 63): providers as a list to tick, then the
/// connection. Saving, testing and removing work as on the classic page.
extension AIKeySettingsView {
    @ViewBuilder
    var betaSections: some View {
        Section {
            BetaIntro(text: String(localized: "只有在聊天里选「用 API 转录」时才会用到。用外部 AI 转录，不用填这里。"))
        }
        Section("服务商") {
            ForEach(AIProvider.allCases) { provider in
                let isOn = settings.selectedProvider == provider
                Button { settings.selectedProvider = provider } label: {
                    HStack(spacing: 12) {
                        Text(verbatim: provider.displayName).foregroundStyle(ChatStyle.text)
                        Spacer(minLength: 0)
                        if isOn { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(ChatStyle.link) }
                    }
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(settings.isTesting)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityIdentifier("aiProvider-\(provider.rawValue)")
            }
        }
        betaConnection
        betaTest
        if settings.hasSavedKey {
            Section {
                Button("移除 API Key", role: .destructive) { confirmsRemoval = true }
                    .foregroundStyle(ChatStyle.danger)
                    .disabled(settings.isTesting)
                    .accessibilityIdentifier("openAIKeyRemove")
            }
        }
    }

    private var betaConnection: some View {
        Section {
            Group {
                if !settings.regions.isEmpty {
                    betaChoice(String(localized: "地域"),
                               value: settings.regions.first { $0.id == settings.regionInput }?.name ?? "", id: "aiRegionPicker") {
                        ForEach(settings.regions) { region in
                            Button { settings.regionInput = region.id } label: { Text(verbatim: region.name) }
                        }
                    }
                }
                if settings.selectedProvider == .custom {
                    betaField("Base URL", prompt: "https://api.example.com/v1", text: $settings.baseURLInput, id: "aiBaseURLInput")
                        .keyboardType(.URL)
                        .focused($focus, equals: .baseURL)
                }
                if !settings.modelChoices.isEmpty {
                    betaChoice(String(localized: "模型"),
                               value: settings.usesCustomModel ? String(localized: "自定义模型名") : settings.modelPickerSelection,
                               id: "openAIModelPicker") {
                        ForEach(settings.modelChoices, id: \.self) { model in
                            Button { settings.modelPickerSelection = model } label: {
                                Text(verbatim: model == settings.selectedProvider.defaultModel ? String(localized: "\(model)（默认）") : model)
                            }
                        }
                        Button("自定义模型名") { settings.modelPickerSelection = AISettings.customModelTag }
                    }
                }
                if settings.modelChoices.isEmpty || settings.usesCustomModel {
                    betaField(String(localized: "模型名"),
                              prompt: settings.selectedProvider.defaultModel.isEmpty ? String(localized: "例如 kimi-k2.6") : settings.selectedProvider.defaultModel,
                              text: $settings.modelInput, id: "openAIModelInput")
                        .keyboardType(.asciiCapable)
                        .focused($focus, equals: .model)
                }
                LabeledContent("API Key") {
                    SecureField(settings.hasSavedKey ? "已保存，填新的会替换" : "还没有填", text: $settings.keyInput)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .privacySensitive()
                        .focused($focus, equals: .key)
                        .accessibilityIdentifier("openAIKeyInput")
                }
            }
            .disabled(settings.isTesting)
        } header: {
            Text("连接")
        } footer: {
            Text(String(localized: "记账的原话会发给这家服务商。每家的模型和 API Key 分开保存，Key 只存在这部 iPhone 的钥匙串里。")
                 + Self.providerNote(settings.selectedProvider)).pageNote()
        }
    }

    private var betaTest: some View {
        Section {
            if let message = settings.message {
                Text(verbatim: message)
                    .foregroundStyle(settings.messageIsError ? ChatStyle.danger : ChatStyle.income)
                    .accessibilityIdentifier("openAISettingsMessage")
            }
            if settings.isTesting {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在测试连接…").foregroundStyle(ChatStyle.note)
                    Spacer(minLength: 0)
                    Button("取消测试") { settings.cancelTest() }.buttonStyle(.borderless).foregroundStyle(ChatStyle.link)
                }
            } else {
                Button("测试连接") {
                    focus = nil
                    settings.testConnection()
                }
                .foregroundStyle(ChatStyle.link)
                .accessibilityIdentifier("openAIConnectionTest")
            }
        } footer: {
            Text("测试只检查 Key 和模型能不能用，不会发送原话、账目或余额。").pageNote()
        }
    }

    private func betaChoice<Items: View>(_ title: String, value: String, id: String,
                                         @ViewBuilder items: () -> Items) -> some View {
        LabeledContent(title) {
            Menu { items() } label: {
                Text(verbatim: value).foregroundStyle(ChatStyle.link)
            }
            .accessibilityIdentifier(id)
        }
    }

    private func betaField(_ title: String, prompt: String, text: Binding<String>, id: String) -> some View {
        LabeledContent(title) {
            TextField(prompt, text: text)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier(id)
        }
    }
}
