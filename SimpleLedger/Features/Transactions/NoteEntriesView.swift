import SwiftData
import SwiftUI

/// 3.1「按原文记账」(design 05a–05d): an untranscribed note is logged by hand
/// as one or more records, saved together. The note card stays pinned at the
/// top; only one entry is open at a time; nothing is saved until every entry
/// has its amount, category, content and payment method.
struct NoteEntriesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var entries: [NoteEntry]
    @State private var expandedID: UUID
    @State private var saver = NoteEntriesSaver()
    @State private var accounts: [AccountSnapshot] = []
    @State private var groups: [AccountGroupSnapshot] = []
    @State private var accountNames: [UUID: String] = [:]
    @State private var accountLoadFailed = false
    @State private var exchangeItem: IdentifiedExchange?
    @State private var notice: String?
    @State private var errorMessage: String?
    @State private var confirmsDiscard = false
    /// 05c: no error look before the first Save.
    @State private var triedSaving = false
    /// Changes on every blocked Save, so the open entry scrolls into view
    /// even when it was already open.
    @State private var scrollRequest = UUID()
    @State private var noteExpanded = false
    @State private var noteIsTruncated = false
    @FocusState private var isEditing: Bool

    let source: RawEntrySourceSnapshot
    let onSaved: () -> Void
    @Environment(\.isBeta) private var isBeta

    init(source: RawEntrySourceSnapshot, onSaved: @escaping () -> Void) {
        self.source = source
        self.onSaved = onSaved
        let first = NoteEntry(noteCreatedAt: source.createdAt)
        _entries = State(initialValue: [first])
        _expandedID = State(initialValue: first.id)
    }

    private var isBusy: Bool { saver.isSaving || saver.isCompleted }
    private var hasUnsavedInput: Bool { entries.contains { $0.hasTypedText } }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                PageForm {
                    ForEach($entries) { $entry in
                        entrySections($entry)
                    }
                    Section {
                        Button(action: addEntry) {
                            Label("再加一笔", systemImage: "plus")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 50)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                        .background(Color.accentColor.opacity(0.15), in: .capsule)
                        .accessibilityIdentifier("noteAddEntry")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    } footer: {
                        if isBeta {
                            Text("一句话里有几笔就加几笔，最后一起保存。日期默认是说这句话的那天。").pageNote()
                                .accessibilityIdentifier("manualSourceFooter")
                        } else { Text("一条原文里有几笔收支，就点「再加一笔」分开记，最后一起保存。日期沿用这条记录的保存时间，币种跟所在地。保存后这条原文移到「已入账」。")
                            .accessibilityIdentifier("manualSourceFooter") }
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) { noteCard }
                .onChange(of: expandedID) { _, id in
                    withAnimation { proxy.scrollTo(id, anchor: .top) }
                }
                .onChange(of: scrollRequest) { _, _ in
                    withAnimation { proxy.scrollTo(expandedID, anchor: .top) }
                }
            }
            .disabled(isBusy)
            .scrollDismissesKeyboard(.interactively)
            .onAppear(perform: loadAccounts)
            .navigationTitle("按原文记账")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: cancel).betaPlain()
                        .disabled(isBusy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(entries.count > 1 ? String(localized: "保存（\(entries.count) 笔）") : String(localized: "保存"),
                           action: save)
                        .fontWeight(.semibold)
                        .buttonStyle(.glassProminent)
                        .betaAction()
                        .disabled(isBusy || entries.contains { !$0.isExchange && $0.draft.isBlockedByCurrency(in: groups) })
                        .accessibilityIdentifier("manualSave")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { isEditing = false }
                        .accessibilityIdentifier("keyboardDone")
                }
            }
            .sheet(item: $exchangeItem) { item in
                TransferView(draft: item.draft, onSaved: { loadAccounts() }, onNotice: { notice = $0 })
            }
            .noticeToast($notice)
            .discardConfirmation(isPresented: $confirmsDiscard) { dismiss() }
            .alert("无法保存", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? String(localized: "请检查输入后重试。"))
            }
        }
        .interactiveDismissDisabled(isBusy || hasUnsavedInput)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
    }

    // MARK: Note card (pinned, 05d)

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("原文 · \(RawEntryHistoryPresentation.friendlyTimeText(source.createdAt))", systemImage: "bookmark")
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer()
                if noteIsTruncated || noteExpanded {
                    Button(noteExpanded ? "收起" : "全文") {
                        withAnimation { noteExpanded.toggle() }
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("noteCardMore")
                }
            }
            Text(verbatim: source.originalText)
                .font(.body)
                .lineLimit(noteExpanded ? nil : 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .background(alignment: .top) {
                    // The full height, to know whether three lines cut it off.
                    Text(verbatim: source.originalText).font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { fullHeight = $0 }
                }
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { shownHeight = $0 }
                .accessibilityLabel(source.originalText)
                .accessibilityIdentifier("manualSourceText")
        }
        .padding(16)
        .background(isBeta ? ChatStyle.card : Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.separator, lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(isBeta ? ChatStyle.background : Color(.systemGroupedBackground))
        .onChange(of: fullHeight) { _, _ in updateTruncation() }
        .onChange(of: shownHeight) { _, _ in updateTruncation() }
    }

    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0

    private func updateTruncation() {
        if !noteExpanded { noteIsTruncated = fullHeight > shownHeight + 1 }
    }

    // MARK: Entries (05a–05c)

    private func number(_ entry: NoteEntry) -> Int {
        (entries.firstIndex { $0.id == entry.id } ?? 0) + 1
    }

    private func missing(_ entry: NoteEntry) -> [NoteEntryField] {
        triedSaving ? entry.missing : []
    }

    @ViewBuilder
    private func entrySections(_ entry: Binding<NoteEntry>) -> some View {
        let value = entry.wrappedValue
        let missing = missing(value)
        if entries.count == 1 {
            if !missing.isEmpty {
                Section { stillNeeded(missing) }.id(value.id)
            }
            form(entry, missing: missing)
        } else if value.id == expandedID {
            Section {
                HStack(spacing: 10) {
                    badge(value, hasError: !missing.isEmpty)
                    Text("第 \(number(value)) 笔").font(.subheadline.weight(.semibold))
                    Spacer()
                    deleteButton(value)
                }
                .frame(minHeight: 36)
                if !missing.isEmpty { stillNeeded(missing) }
            }
            .id(value.id)
            form(entry, missing: missing)
        } else {
            Section {
                HStack(spacing: 10) {
                    Button {
                        isEditing = false
                        withAnimation { expandedID = value.id }
                    } label: {
                        HStack(spacing: 10) {
                            badge(value, hasError: !missing.isEmpty)
                            Text(value.summary(accountNames: accountNames, groups: groups))
                                .font(.subheadline)
                                .lineLimit(1)
                                .foregroundStyle(missing.isEmpty ? Color.primary : Color.red)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("noteEntryRow")
                    deleteButton(value)
                }
                .frame(minHeight: 40)
            }
            .id(value.id)
        }
    }

    private func form(_ entry: Binding<NoteEntry>, missing: [NoteEntryField]) -> some View {
        ManualEntrySections(
            draft: entry.draft, isExchange: entry.isExchange, exchangeDraft: entry.exchange,
            transactionID: nil, accounts: accounts, groups: groups,
            accountNames: accountNames, accountLoadFailed: accountLoadFailed,
            reloadAccounts: loadAccounts,
            openExchange: { exchangeItem = IdentifiedExchange(draft: $0) },
            isEditing: $isEditing, choice: entry.choice, missing: Set(missing))
    }

    private func badge(_ entry: NoteEntry, hasError: Bool) -> some View {
        Text("\(number(entry))")
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(hasError ? Color.white : Color.primary)
            .frame(width: 26, height: 26)
            .background(hasError ? Color.red : Color(.tertiarySystemFill), in: .circle)
            .accessibilityHidden(true)
    }

    /// Entry 1 has none; its slot stays so the rows line up (05b).
    @ViewBuilder
    private func deleteButton(_ entry: NoteEntry) -> some View {
        if number(entry) > 1 {
            Button(role: .destructive) { remove(entry) } label: {
                Image(systemName: "trash").font(.body).frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .tint(.red)
            .accessibilityLabel("删除第 \(number(entry)) 笔")
            .accessibilityIdentifier("noteEntryDelete")
        } else {
            Color.clear.frame(width: 44, height: 44)
        }
    }

    private func stillNeeded(_ fields: [NoteEntryField]) -> some View {
        Label(NoteEntryField.stillNeeded(fields), systemImage: "exclamationmark.triangle")
            .font(.subheadline)
            .foregroundStyle(.red)
            .accessibilityIdentifier("noteEntryStillNeeded")
    }

    // MARK: Actions

    private func addEntry() {
        isEditing = false
        let entry = NoteEntry(noteCreatedAt: source.createdAt)
        withAnimation {
            entries.append(entry)
            expandedID = entry.id
        }
    }

    /// Unsaved form data: removed at once, no confirmation (design 05b).
    private func remove(_ entry: NoteEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }), index > 0 else { return }
        isEditing = false
        withAnimation {
            entries.remove(at: index)
            if expandedID == entry.id { expandedID = entries[index - 1].id }
        }
    }

    private func loadAccounts() {
        do {
            accounts = try AccountStore.load(in: modelContext.container)
            groups = try AccountStore.groups(in: modelContext.container)
            accountNames = try AccountStore.names(in: modelContext.container)
            accountLoadFailed = false
            for index in entries.indices {
                entries[index].draft.remapAccount(accounts: accounts, groups: groups)
            }
        } catch {
            accountLoadFailed = true
        }
    }

    private func cancel() {
        isEditing = false
        if hasUnsavedInput { confirmsDiscard = true } else { dismiss() }
    }

    private func save() {
        isEditing = false
        triedSaving = true
        if let first = entries.first(where: { !$0.missing.isEmpty }) {
            // Nothing is saved; the first entry still to fill opens (05c).
            withAnimation { expandedID = first.id }
            scrollRequest = UUID()
            return
        }
        do {
            guard try saver.save(entries, groups: groups, source: source, in: modelContext.container) else { return }
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
