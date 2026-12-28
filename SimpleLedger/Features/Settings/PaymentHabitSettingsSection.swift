import SwiftData
import SwiftUI

/// Small local controls, independent of API credentials and connection testing.
struct PaymentHabitSettingsSection: View {
    @Environment(\.modelContext) private var modelContext
    @State private var enabled = true
    @State private var message: String?
    @State private var failed = false
    private let settings = PaymentHabitSettings.live()

    var body: some View {
        Section {
            Toggle("记住我的支付习惯", isOn: Binding(
                get: { enabled },
                set: { value in
                    settings.isEnabled = value
                    enabled = settings.isEnabled
                    message = nil
                }
            ))
            .tint(.green)
            .accessibilityIdentifier("paymentHabitToggle")
            Button("清除支付习惯", role: .destructive) {
                do {
                    try PaymentPreferenceStore(settings: settings).clear(in: modelContext.container)
                    message = String(localized: "支付习惯已清除，原有交易和账户均保留。")
                    failed = false
                } catch {
                    message = String(localized: "暂时无法确认清除结果，请重试。原有交易和账户均保留。")
                    failed = true
                }
            }
            .accessibilityIdentifier("paymentHabitClear")
            if let message {
                Text(message).foregroundStyle(failed ? Color.red : Color.secondary)
                    .accessibilityIdentifier("paymentHabitMessage")
            }
        } header: {
            Text("支付习惯")
        } footer: {
            Text("仅从你确认入账的交易中学习，用来让 AI 更准确地推断账户。仅主动 AI 转录时发送简短摘要，不发送历史原文或金额。清除不会删除任何交易。").pageNote()
        }
        .onAppear { enabled = settings.isEnabled }
    }
}
