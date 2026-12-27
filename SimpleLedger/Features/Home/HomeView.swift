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
    @State private var showsAIGuide = false
    @State private var hasSavedTransaction = false
    @State private var notice: String?
    /// Read-only counts matching the history page's "未转录"/"待确认" sections; nil when unavailable.
    @State private var untranscribedCount: Int?
    @State private var pendingCount: Int?
    @State private var yesterday: HomeYesterdaySummary?
    @State private var foreignPending = 0
    @State private var location = LocationSettings().current
    @State private var transport = TransportReminder.shared
    @FocusState private var isInputFocused: Bool

    /// Room kept below the content so the floating button never covers the list.
    private var floatingButtonClearance: CGFloat { floatsManualEntry ? 80 : 0 }

    /// At accessibility text sizes the content outgrows the screen, so a floating
    /// button would cover other controls; it joins the content flow instead.
    private var floatsManualEntry: Bool { !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("简记")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("homeTitle")
                    // 3.0 design 01: the location is read-only here (changed in 设置).
                    // One Text so large type wraps like a sentence, not in columns.
                    Text("\(Self.todayText(LedgerClock.now)) · \(Image(systemName: "mappin")) \(LocationTable.localizedName(location))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(Self.todayText(LedgerClock.now))，所在地 \(LocationTable.localizedName(location))")
                    .accessibilityIdentifier("homeDateLocation")
                }
                .padding(.horizontal, 4)

                inputCard

                if recorder.hasSavedEntry {
                    Label("原文已保存到本机，尚未入账", systemImage: "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("rawEntrySaveSuccess")
                }

                shortcutList

                if !floatsManualEntry {
                    HStack {
                        Spacer()
                        manualEntryButton
                    }
                }

                if hasSavedTransaction {
                    Label("已保存到本机", systemImage: "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("manualSaveSuccess")
                }

                // 3.10: always the last item, so nothing above it ever moves.
                if let day = transport.missingDays.first {
                    transportFareCard(day)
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
        // The large title lives in the content; the bar keeps the "简记"
        // title for navigation and accessibility.
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") {
                    isInputFocused = false
                }
                .accessibilityIdentifier("keyboardDone")
            }
        }
        .alert("无法保存", isPresented: $showsSaveError) {
            Button("好", role: .cancel) { }
        } message: {
            Text(saveErrorMessage)
        }
        .sheet(isPresented: $showsAIGuide) {
            AIBookkeepingGuideView()
        }
        .sheet(isPresented: $showsManualEntry, onDismiss: refreshUntranscribedCount) {
            ManualTransactionView(onSaved: { hasSavedTransaction = true }, onNotice: { notice = $0 })
        }
        .noticeToast($notice)
        .onAppear(perform: refreshUntranscribedCount)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshUntranscribedCount() }
        }
        // A fare saved from the card or a notification may change the 昨天 row.
        .onChange(of: transport.missingDays) { refreshUntranscribedCount() }
    }

    /// Design 01 (方案 B): the save button is a small blue capsule inside the card.
    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 3.5 (user request): what to include stays visible while typing;
            // only the example is a placeholder and goes away.
            Text("请写上：消费了什么、金额、币种、付款账户")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("homeInputHint")
            TextField(
                "例如：麻辣香锅 9.3新币 DBS卡",
                text: $recorder.input,
                axis: .vertical
            )
            .font(.title3)
            .lineLimit(6...14)
            .textFieldStyle(.plain)
            // With the line above, the card keeps its 3.3 height, so on the smallest
            // iPhone the 历史记录 count stays clear of the floating "+" after a save.
            .frame(maxWidth: .infinity, minHeight: dynamicTypeSize.isAccessibilitySize ? 120 : 170,
                   alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { isInputFocused = true }
            .focused($isInputFocused)
            .accessibilityLabel("记录内容")
            .accessibilityIdentifier("transactionInput")

            HStack(alignment: .center) {
                Text("只保存在本机 · 不调用 AI")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                // 3.0: opens the AI 记账说明 sheet; fixed size so neither the
                // text nor the save button moves.
                Button { showsAIGuide = true } label: {
                    Image(systemName: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(Color.blue)
                        .frame(width: 28, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("AI 记账说明")
                .accessibilityIdentifier("homeAIGuide")
                Spacer(minLength: 8)
                Button(action: saveRawEntry) {
                    Text("保存")
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .disabled(!recorder.canSave)
                .accessibilityIdentifier("rawEntrySave")
            }
        }
        .padding(20)
        .cardBackground(radius: 28)
    }

    private func saveRawEntry() {
        isInputFocused = false
        hasSavedTransaction = false
        do {
            _ = try recorder.save(in: modelContext.container)
        } catch {
            saveErrorMessage = error.localizedDescription
            showsSaveError = true
        }
        refreshUntranscribedCount()
    }

    /// Design 01: one grouped list — 昨天 (blue), 外币往来 (orange), 历史记录
    /// (grey). Counts are light grey text on the right, never badges.
    /// The lines between rows run from the icon to the arrow, equal on both sides (3.5).
    private var shortcutList: some View {
        VStack(spacing: 0) {
            if let yesterday {
                NavigationLink(value: yesterday.destination) {
                    shortcutRow(icon: "calendar", color: .blue, title: yesterday.title, trailing: nil)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("homeYesterdayRow")
                Divider().padding(.horizontal, 16)
            }
            NavigationLink {
                ForeignActivityView()
            } label: {
                shortcutRow(icon: "arrow.left.arrow.right", color: .orange, title: String(localized: "外币往来"),
                            trailing: foreignPending > 0 ? String(localized: "\(foreignPending) 条待补充") : nil)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("homeForeignRow")
            Divider().padding(.horizontal, 16)
            NavigationLink(value: AppDestination.history) {
                shortcutRow(icon: "clock", color: .gray, title: String(localized: "历史记录"),
                            trailing: outstandingCount > 0 ? String(localized: "\(outstandingCount) 条待处理") : nil)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("历史记录")
            .accessibilityValue(historyAccessibilityValue)
            .accessibilityIdentifier("homeHistoryButton")
        }
        .cardBackground(radius: 28)
    }

    /// 3.10: one day at a time, oldest first. It stays clear of the floating "+".
    private func transportFareCard(_ day: Date) -> some View {
        Button {
            isInputFocused = false
            transport.openEntry(for: day)
        } label: {
            shortcutRow(icon: "tram.fill", color: .green, title: Self.transportFareTitle(day), trailing: nil)
                .cardBackground(radius: 28)
        }
        .buttonStyle(.plain)
        .padding(.trailing, floatsManualEntry ? 84 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("homeTransportFareCard")
    }

    private static func transportFareTitle(_ day: Date) -> String {
        switch day {
        case LedgerClock.today: String(localized: "今天的交通费还没记")
        case TransportFareDays.offset(-1, from: LedgerClock.today): String(localized: "昨天的交通费还没记")
        default: String(localized: "\(AppDateFormat.string(day, "M月d日"))的交通费还没记")
        }
    }

    private func shortcutRow(icon: String, color: Color, title: String, trailing: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(color, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(title).foregroundStyle(.primary)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(.subheadline).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }

    private static func todayText(_ date: Date) -> String {
        AppDateFormat.string(date, "M月d日 EEEE")
    }

    /// Untranscribed plus pending-confirmation entries ("N 条待处理").
    private var outstandingCount: Int {
        (untranscribedCount ?? 0) + (pendingCount ?? 0)
    }

    private var historyAccessibilityValue: String {
        var parts: [String] = []
        if let count = untranscribedCount, count > 0 { parts.append(String(localized: "\(count) 条待转录")) }
        if let count = pendingCount, count > 0 { parts.append(String(localized: "\(count) 条待确认")) }
        if parts.isEmpty, untranscribedCount != nil { return String(localized: "暂无待处理记录") }
        return parts.joined(separator: AppText.comma)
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
        yesterday = (try? DailySpendingReportReader.load(in: modelContext.container, relativeTo: LedgerClock.now))
            .map { HomeYesterdaySummary($0) }
        foreignPending = ForeignActivityReader.pendingCount(in: modelContext.container)
        location = LocationSettings().current
    }
}

#Preview {
    NavigationStack {
        HomeView()
            .navigationTitle(String(localized: "简记"))
    }
    .modelContainer(for: [Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                          PendingCandidateGroup.self, PendingTransactionCandidate.self], inMemory: true)
}
