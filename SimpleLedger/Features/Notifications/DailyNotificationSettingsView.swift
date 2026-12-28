import SwiftUI
import UIKit

struct DailyNotificationSettingsView: View {
    @Environment(DailyNotificationScheduler.self) private var scheduler
    @Environment(\.openURL) private var openURL
    @Environment(\.isBeta) private var isBeta
    @State private var selectedTime = LedgerClock.now

    var body: some View {
        PageForm {
            if isBeta { betaSections } else { classicSections }
        }
        .navigationTitle("每日提醒")
        .innerTitleMode()
        .task {
            await scheduler.refresh()
            selectedTime = LedgerTransaction.transactionCalendar.date(bySettingHour: scheduler.settings.hour,
                minute: scheduler.settings.minute, second: 0, of: LedgerClock.now)!
        }
    }

    @ViewBuilder
    private var classicSections: some View {
        Section {
            Toggle("每日提醒", isOn: Binding(get: { scheduler.settings.isEnabled }, set: { enabled in
                var settings = scheduler.settings
                settings.isEnabled = enabled
                Task { await scheduler.update(settings) }
            }))
            .tint(.green)
            .accessibilityIdentifier("dailyNotificationEnabled")
            .disabled(scheduler.isBusy)
            DatePicker("提醒时间", selection: $selectedTime, displayedComponents: .hourAndMinute)
                .environment(\.calendar, LedgerTransaction.transactionCalendar)
                .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
                .accessibilityIdentifier("dailyNotificationTime")
                .disabled(scheduler.isBusy)
            Button("保存提醒时间") {
                let parts = LedgerTransaction.transactionCalendar.dateComponents([.hour, .minute], from: selectedTime)
                var settings = scheduler.settings
                settings.hour = parts.hour!
                settings.minute = parts.minute!
                Task { await scheduler.update(settings) }
            }
            .disabled(scheduler.isBusy)
            .accessibilityIdentifier("dailyNotificationSaveTime")
            LabeledContent("已保存时间", value: String(format: "%02d:%02d", scheduler.settings.hour, scheduler.settings.minute))
                .accessibilityIdentifier("dailyNotificationSavedTime")
        } footer: {
            Text("默认 08:00，按手机时间提醒。当天时间已过或提醒可能已发出时，从次日安排；改时不会补发当天提醒。").pageNote()
        }
        Section {
            LabeledContent("通知权限", value: scheduler.permission.label)
                .accessibilityIdentifier("dailyNotificationPermission")
            if !scheduler.permission.permitsScheduling && scheduler.permission != .notDetermined {
                Button("打开系统通知设置") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
            }
            if scheduler.isBusy { ProgressView("正在核对通知…") }
            if let message = scheduler.message {
                Text(message).foregroundStyle(.red).accessibilityIdentifier("dailyNotificationError")
            }
            if !scheduler.settings.isEnabled {
                Text("每日提醒已关闭")
                    .accessibilityIdentifier("dailyNotificationDisabled")
            } else if !scheduler.permission.permitsScheduling {
                Text("尚未安排提醒；本地记账不受影响。")
            } else if let through = scheduler.scheduledThrough {
                Text("已安排 \(scheduler.scheduledCount) 次提醒，至 \(LedgerPresentation.dateTitle(through))")
                    .accessibilityIdentifier("dailyNotificationSchedule")
            } else {
                Text("暂无待发提醒，请重试核对。")
            }
            LabeledContent("待发提醒", value: String(localized: "\(scheduler.scheduledCount) 次"))
                .accessibilityIdentifier("dailyNotificationPendingCount")
            Button("重新核对通知") { Task { await scheduler.refresh() } }
                .disabled(scheduler.isBusy)
        } footer: {
            Text("每次打开 App 将自动安排未来 45 天的提醒；如超过 45 天未打开，提醒将暂停，再次打开即可恢复。iOS 可能延迟或抑制通知，无法保证准时送达。").pageNote()
        }
        Section {
            NavigationLink("查看昨天的记录与支出") { DailySpendingReportView() }
                .accessibilityIdentifier("dailyReportLink")
        } footer: {
            Text("通知会写出前一天的支出笔数；有未转录或待确认记录时先提醒处理。每次打开或离开简记都会按最新账目更新待发通知。通知不会调用 AI，也不会自动入账。").pageNote()
        }
    }

    /// Screen 64. 保存提醒时间 shows only while the time differs from the saved one.
    @ViewBuilder
    private var betaSections: some View {
        let parts = LedgerTransaction.transactionCalendar.dateComponents([.hour, .minute], from: selectedTime)
        Section {
            BetaIntro(text: String(localized: "每天早上告诉你前一天花了多少。有没处理的记录时，会先提醒你处理。"))
            Toggle("每日提醒", isOn: Binding(get: { scheduler.settings.isEnabled }, set: { setEnabled($0) }))
                .disabled(scheduler.isBusy)
                .accessibilityIdentifier("dailyNotificationEnabled")
            LabeledContent("时间") {
                DatePicker("时间", selection: $selectedTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .environment(\.calendar, LedgerTransaction.transactionCalendar)
                    .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
                    .accessibilityIdentifier("dailyNotificationTime")
            }
            .disabled(scheduler.isBusy)
            if parts.hour != scheduler.settings.hour || parts.minute != scheduler.settings.minute {
                Button("保存提醒时间", action: saveTime)
                    .foregroundStyle(ChatStyle.link)
                    .disabled(scheduler.isBusy)
                    .accessibilityIdentifier("dailyNotificationSaveTime")
            }
            LabeledContent("通知权限", value: scheduler.permission.label)
                .accessibilityIdentifier("dailyNotificationPermission")
            if !scheduler.permission.permitsScheduling && scheduler.permission != .notDetermined {
                Button("打开系统通知设置") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                .foregroundStyle(ChatStyle.link)
            }
            LabeledContent("已经安排到", value: scheduler.settings.isEnabled && scheduler.permission.permitsScheduling
                           ? scheduler.scheduledThrough.map { LedgerPresentation.dateTitle($0) } ?? String(localized: "还没安排")
                           : String(localized: "还没安排"))
                .accessibilityIdentifier("dailyNotificationSchedule")
            if let message = scheduler.message {
                Text(message).foregroundStyle(ChatStyle.danger).accessibilityIdentifier("dailyNotificationError")
            }
        } footer: {
            Text("连续 45 天没打开简记，提醒会停，打开一次就会继续。").pageNote()
        }
        Section {
            NavigationLink { DailySpendingReportView() } label: {
                Text("看昨天的记录").foregroundStyle(ChatStyle.link)
            }
            .accessibilityIdentifier("dailyReportLink")
            if scheduler.isBusy {
                ProgressView("正在核对通知…")
            } else {
                Button("重新核对通知") { Task { await scheduler.refresh() } }.foregroundStyle(ChatStyle.link)
            }
        }
    }

    private func setEnabled(_ enabled: Bool) {
        var settings = scheduler.settings
        settings.isEnabled = enabled
        Task { await scheduler.update(settings) }
    }

    private func saveTime() {
        let parts = LedgerTransaction.transactionCalendar.dateComponents([.hour, .minute], from: selectedTime)
        var settings = scheduler.settings
        settings.hour = parts.hour!
        settings.minute = parts.minute!
        Task { await scheduler.update(settings) }
    }
}

/// Compact group on the Settings home: on/off and the saved time. Details,
/// permission state and time editing stay on the full page.
struct DailyNotificationSummarySection: View {
    @Environment(DailyNotificationScheduler.self) private var scheduler

    var body: some View {
        Section {
            Toggle("每日提醒", isOn: Binding(get: { scheduler.settings.isEnabled }, set: { enabled in
                var settings = scheduler.settings
                settings.isEnabled = enabled
                Task { await scheduler.update(settings) }
            }))
            .disabled(scheduler.isBusy)
            .tint(.green)
            .accessibilityIdentifier("settingsDailyNotificationToggle")
            NavigationLink { DailyNotificationSettingsView() } label: {
                LabeledContent("时间", value: String(format: "%02d:%02d", scheduler.settings.hour, scheduler.settings.minute))
            }
            .accessibilityIdentifier("dailyNotificationSettingsLink")
        } header: {
            Text("每日提醒")
        } footer: {
            Text("按手机时间，每天最多一条。如有未处理的记录，将优先提醒处理。").pageNote()
        }
    }
}
