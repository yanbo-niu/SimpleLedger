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
            .accessibilityIdentifier("paymentHabitToggle")
            Button("清除支付习惯", role: .destructive) {
                do {
                    try PaymentPreferenceStore(settings: settings).clear(in: modelContext.container)
                    message = "支付习惯已清除，原有交易和账户均保留。"
                    failed = false
                } catch {
                    message = "暂时无法确认清除结果，请重试。原有交易和账户均保留。"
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
            Text("默认开启，只从批准后的账户选择积累本机习惯，手动更正权重更高。仅主动 AI 转录时发送简短习惯摘要，不发送历史原文或金额。关闭后不再学习或使用习惯，已有习惯可随时清除；AI 仍会根据当前语义和账户提出建议。")
        }
        .onAppear { enabled = settings.isEnabled }
    }
}
