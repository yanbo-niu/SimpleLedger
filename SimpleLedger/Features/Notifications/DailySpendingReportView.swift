import Combine
import SwiftData
import SwiftUI
import UIKit

struct DailySpendingReportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var report: DailySpendingReport?
    @State private var failed = false

    var body: some View {
        PageList {
            if let report {
                Section {
                    Text(report.dateText)
                        .font(.headline)
                        .accessibilityIdentifier("dailyReportDate")
                    switch report.state {
                    case .unfinished:
                        Text("有未完成记录，请转录或确认")
                            .accessibilityIdentifier("dailyReportStatus")
                        Text("相关原文或候选仍需处理，暂不显示完整支出合计。")
                            .foregroundStyle(.secondary)
                    case .needsReview(let count):
                        Text("有 \(count) 笔交易待核对")
                            .accessibilityIdentifier("dailyReportStatus")
                        Text("有待核对的交易，暂不显示完整支出合计，请在账本中处理。")
                            .foregroundStyle(.secondary)
                    case .complete(let count, let totals):
                        Text(count == 0 ? "昨天没有已入账的个人支出" : "昨天已入账的个人支出")
                            .accessibilityIdentifier("dailyReportStatus")
                        valueRow(String(localized: "个人支出笔数"), value: String(localized: "\(count) 笔"), id: "dailyReportExpenseCount")
                        // 3.0: one total per currency, never added up.
                        ForEach(totals.keys.sorted { CurrencyTable.order($0) < CurrencyTable.order($1) }, id: \.self) { code in
                            valueRow(String(localized: "个人支出合计"), value: Money.display(totals[code] ?? 0, currency: code),
                                     id: totals.count == 1 ? "dailyReportExpenseAmount" : "dailyReportExpenseAmount-\(code)")
                        }
                    }
                } header: {
                    Text("昨天的记录与支出")
                } footer: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("统计前一天，各币种分开合计。未指定账户的个人支出计入；兑换／转账和待确认候选不计入。").pageNote()
                        Text("本次读取：\(report.calculationTimeText)（新加坡）").pageNote()
                            .accessibilityIdentifier("dailyReportCalculatedAt")
                    }
                }
            } else if failed {
                Section("昨天的记录暂不可用") {
                    Text("无法读取昨天的记录，请重试。原文和账本均已保留。")
                        .accessibilityIdentifier("dailyReportError")
                    Button("重试读取", action: load)
                        .betaLink()
                        .accessibilityIdentifier("dailyReportRetry")
                }
            } else {
                ProgressView("正在读取昨天的记录…")
            }

            Section {
                if InterfaceSettings.shared.style == .beta {
                    Button("查看记录") {
                        DailyNotificationRoute.shared.showsReport = false
                        DailyNotificationRoute.shared.opensChat = true
                    }
                    .betaLink()
                    .accessibilityIdentifier("dailyReportChat")
                } else {
                    NavigationLink("查看历史记录") { RawEntryHistoryView() }
                        .accessibilityIdentifier("dailyReportHistory")
                }
                NavigationLink { LedgerView() } label: { Text("查看账本").betaLink() }
                    .accessibilityIdentifier("dailyReportLedger")
                Button("重新计算", action: load)
                    .betaLink()
                    .accessibilityIdentifier("dailyReportRefresh")
            } footer: {
                Text("通知仅作提醒；此处显示打开 App 时重新读取的结果，补录、修改或删除后会更新。").pageNote()
            }
        }
        .navigationTitle("昨天的记录")
        .innerTitleMode()
        .onAppear(perform: load)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in load() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in load() }
        .task {
            // A screen left open across midnight must move to the new previous day.
            while !Task.isCancelled {
                let now = LedgerClock.now
                let end = FinancialSummaryCalendar.interval(for: .day, containing: now).end
                do {
                    try await Task.sleep(for: .seconds(max(1, end.timeIntervalSince(now) + 0.1)))
                } catch { return }
                if scenePhase == .active { load() }
            }
        }
    }

    private func valueRow(_ title: String, value: String, id: String) -> some View {
        LabeledContent(title, value: value)
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .accessibilityIdentifier(id)
    }

    private func load() {
        do {
            report = try DailySpendingReportReader.load(in: modelContext.container, relativeTo: LedgerClock.now)
            failed = false
        } catch {
            report = nil
            failed = true
        }
    }
}
