import SwiftData
import SwiftUI
import UIKit

/// 3.10「交通费提醒」: on/off, time and default account on the Settings home.
struct TransportReminderSettingsSection: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @State private var reminder = TransportReminder.shared
    @State private var groups: [AccountGroupSnapshot] = []

    private var container: ModelContainer { modelContext.container }

    /// The saved choice, or nil when that account can no longer be used.
    private var chosenAccount: UUID? {
        groups.contains { $0.id == reminder.state.accountID } ? reminder.state.accountID : nil
    }

    var body: some View {
        Section {
            Toggle("交通费提醒", isOn: Binding(get: { reminder.state.isEnabled }, set: { enabled in
                Task { await reminder.setEnabled(enabled, in: container) }
            }))
            .tint(.green)
            .accessibilityIdentifier("transportReminderToggle")
            if reminder.state.isEnabled {
                DatePicker("提醒时间", selection: Binding(get: { reminder.state.fireDate(on: LedgerClock.today) }, set: { date in
                    let parts = LedgerTransaction.transactionCalendar.dateComponents([.hour, .minute], from: date)
                    Task { await reminder.setTime(hour: parts.hour!, minute: parts.minute!, in: container) }
                }), displayedComponents: .hourAndMinute)
                .environment(\.calendar, LedgerTransaction.transactionCalendar)
                .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
                .accessibilityIdentifier("transportReminderTime")
                Picker("默认账户", selection: Binding(get: { chosenAccount }, set: { id in
                    Task { await reminder.setAccount(id, in: container) }
                })) {
                    if chosenAccount == nil { Text("请选择").tag(UUID?.none) }
                    ForEach(groups) { group in
                        Text(verbatim: "\(group.name)（\(TransportFareAccount.line(of: group)?.currency ?? "")）").tag(UUID?.some(group.id))
                    }
                }
                .accessibilityIdentifier("transportReminderAccount")
                if chosenAccount == nil {
                    Text(groups.isEmpty ? "还没有可用的账户，请先到“账户”里新建。" : "选好默认账户后才会提醒。")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("transportReminderNeedsAccount")
                }
                if reminder.permission == .denied || reminder.permission == .alertsDisabled {
                    Text("通知未开启，晚上不会提醒。")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("transportReminderDenied")
                    Button("打开系统通知设置") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                    .betaLink()
                }
                if reminder.schedulingFailed {
                    Text("提醒没有安排好，请关闭后重新打开。").foregroundStyle(.red)
                }
            }
        } header: {
            Text("交通费提醒")
        } footer: {
            Text("每天到时间询问当天的交通费合计，可直接在通知里填写。当天已有“交通”支出时不再提醒。").pageNote()
        }
        .task {
            groups = TransportFareAccount.eligible((try? AccountStore.groups(in: container)) ?? [])
            await reminder.refresh(in: container)
        }
    }
}
