import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var recorder = RawEntryRecorder()
    @State private var showsSaveError = false
    @State private var saveErrorMessage = ""
    @State private var showsManualEntry = false
    @State private var hasSavedTransaction = false
    /// Read-only counts matching the history page's "未转录"/"待确认" sections; nil when unavailable.
    @State private var untranscribedCount: Int?
    @State private var pendingCount: Int?
    @State private var yesterday: HomeYesterdaySummary?
    @FocusState private var isInputFocused: Bool

    /// Room kept below the content so the floating button never covers the history bar.
    private var floatingButtonClearance: CGFloat { floatsManualEntry ? 80 : 0 }

    /// At accessibility text sizes the content outgrows the screen, so a floating
    /// button would cover other controls; it joins the content flow instead.
    private var floatsManualEntry: Bool { !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("简记")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("homeTitle")
                        Text(Self.todayText(.now))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    historyButton
                }
                .padding(.horizontal, 4)

                inputCard

                Button {
                    isInputFocused = false
                    hasSavedTransaction = false
                    do {
                        _ = try recorder.save(in: modelContext.container)
                    } catch {
                        saveErrorMessage = error.localizedDescription
                        showsSaveError = true
                    }
                    refreshUntranscribedCount()
                } label: {
                    Text("保存记录").primaryLabelFrame()
                }
                .primaryActionStyle()
                .disabled(!recorder.canSave)
                .accessibilityIdentifier("rawEntrySave")

                if recorder.hasSavedEntry {
                    Label("原文已保存到本机，尚未入账。", systemImage: "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("rawEntrySaveSuccess")
                }

                yesterdayRow

                if !floatsManualEntry {
                    HStack {
                        Spacer()
                        manualEntryButton
                    }
                }

                if hasSavedTransaction {
                    Label("已保存到本机。", systemImage: "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("manualSaveSuccess")
                }
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24 + floatingButtonClearance)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottomTrailing) {
            if floatsManualEntry && !isInputFocused {
                manualEntryButton
                    .padding(.trailing, 16)
                    .padding(.bottom, 8)
            }
        }
        // The large title lives in the content next to the history capsule;
        // the bar keeps the "简记" title for navigation and accessibility.
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") {
                    isInputFocused = false
                }
            }
        }
        .alert("无法保存", isPresented: $showsSaveError) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(saveErrorMessage)
        }
        .sheet(isPresented: $showsManualEntry, onDismiss: refreshUntranscribedCount) {
            ManualTransactionView {
                hasSavedTransaction = true
            }
        }
        .onAppear(perform: refreshUntranscribedCount)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshUntranscribedCount() }
        }
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(
                "例如：今天中午吃蛋包饭花了5块8",
                text: $recorder.input,
                axis: .vertical
            )
            .font(.title3)
            .lineLimit(8...14)
            .textFieldStyle(.plain)
            .frame(maxWidth: .infinity, minHeight: dynamicTypeSize.isAccessibilitySize ? 120 : 260,
                   alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { isInputFocused = true }
            .focused($isInputFocused)
            .accessibilityLabel("记录内容")
            .accessibilityIdentifier("transactionInput")

            HStack {
                Text("只保存在本机 · 不调用 AI")
                Spacer()
                Text("\(recorder.input.count) 字").monospacedDigit()
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
        .padding(20)
        .cardBackground(radius: 28)
    }

    /// Read-only, from the same report as the notification and the yesterday
    /// page. Unfinished work never shows a partial amount.
    @ViewBuilder
    private var yesterdayRow: some View {
        if let yesterday {
            NavigationLink(value: yesterday.destination) {
                HStack(spacing: 12) {
                    Image(systemName: "calendar")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.tint)
                        .frame(width: 32, height: 32)
                        .background(Color.accentColor.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Text(yesterday.title)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    if let amount = yesterday.amount {
                        Text(amount).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 56)
                .cardBackground(radius: 28)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("homeYesterdayRow")
        }
    }

    private static func todayText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: date)
    }

    /// Untranscribed plus pending-confirmation entries, shown as a small badge.
    private var outstandingCount: Int {
        (untranscribedCount ?? 0) + (pendingCount ?? 0)
    }

    private var historyAccessibilityValue: String {
        var parts: [String] = []
        if let count = untranscribedCount, count > 0 { parts.append("\(count) 条待转录") }
        if let count = pendingCount, count > 0 { parts.append("\(count) 条待确认") }
        if parts.isEmpty, untranscribedCount != nil { return "没有待处理" }
        return parts.joined(separator: "，")
    }

    private var historyButton: some View {
        NavigationLink(value: AppDestination.history) {
            HStack(spacing: 8) {
                Label("历史记录", systemImage: "clock")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                if outstandingCount > 0 {
                    Text(outstandingCount > 99 ? "99+" : "\(outstandingCount)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 24, minHeight: 24)
                        .background(Color.red, in: Capsule())
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 32)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .tint(.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("历史记录")
        .accessibilityValue(historyAccessibilityValue)
        .accessibilityIdentifier("homeHistoryButton")
    }

    private var manualEntryButton: some View {
        Button {
            isInputFocused = false
            hasSavedTransaction = false
            showsManualEntry = true
        } label: {
            Image(systemName: "plus")
                .font(.title2.weight(.medium))
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .accessibilityLabel("手动记账")
        .accessibilityIdentifier("homeManualEntryButton")
    }

    /// Reuses the history reader so the badge always equals the section counts.
    private func refreshUntranscribedCount() {
        do {
            let items = try RawEntryHistoryReader.load(in: modelContext.container)
            untranscribedCount = items.filter { $0.filter == .untranscribed }.count
            pendingCount = items.filter { $0.filter == .pending }.count
        } catch {
            untranscribedCount = nil
            pendingCount = nil
        }
        yesterday = (try? DailySpendingReportReader.load(in: modelContext.container, relativeTo: .now))
            .map { HomeYesterdaySummary($0) }
    }
}

/// Display text for the home "昨天" row, derived from a fresh dated report.
struct HomeYesterdaySummary: Equatable {
    let title: String
    let amount: String?
    let destination: AppDestination

    init(_ report: DailySpendingReport) {
        switch report.state {
        case .unfinished(let work):
            let sources = work.sourceIDs.union(work.undatedSourceIDs).count
            let count = sources > 0 ? sources : work.candidateIDs.union(work.undatedCandidateIDs).count
            title = "昨天还有 \(count) 条没处理"
            amount = nil
            destination = .history
        case .needsReview(let count):
            title = "昨天有 \(count) 笔账需要核对"
            amount = nil
            destination = .yesterdayLedger
        case .complete(let count, let cents):
            title = count == 0 ? "昨天没有支出" : "昨天 \(count) 笔支出"
            amount = "S$" + SGDAmount.grouped(cents)
            destination = .yesterdayLedger
        }
    }
}

#Preview {
    NavigationStack {
        HomeView()
            .navigationTitle("简记")
    }
    .modelContainer(for: [Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                          PendingCandidateGroup.self, PendingTransactionCandidate.self], inMemory: true)
}
