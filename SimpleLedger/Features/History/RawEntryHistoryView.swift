import SwiftData
import SwiftUI

/// 2.3 history: two segments (未转录 / 待批准); 已入账 opens from the "…" menu
/// as the same view with `showsApprovedOnly`.
///
/// This file holds the screen's state, layout and actions. The pieces live in
/// RawEntryHistoryView+Bars (header, footer, bottom bars, undo toast),
/// +RecordCards (未转录／已入账 cards) and +PendingCards (待确认 cards and inline fixes).
struct RawEntryHistoryView: View {
    var showsApprovedOnly = false

    @Environment(\.modelContext) var modelContext
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @State var filter: RawEntryHistoryFilter = .untranscribed
    @State var records: [RawEntryHistoryRecord] = []
    @State var loadFailed = false
    @State var selection = RawEntryHistorySelection()
    @State var pendingDeletion: RawEntryDeletionRequest?
    @State var showsDeleteConfirmation = false
    @State var deleteError: String?
    @State var transcriptionTask: Task<Void, Never>?
    @State var candidateSource: RawEntryHistoryRecord?
    /// 3.0（2026-11-29）：轻点未转录记录弹出的原文卡片，及卡片关闭后要做的事。
    @State var recordSheet: RawEntryHistoryRecord?
    @State var recordSheetAction: (record: RawEntryHistoryRecord, action: RawEntryRecordSheet.Action)?
    /// 3.0（2026-11-29）：「按原文自己填」打开的记账页。
    @State var manualFillRecord: RawEntryHistoryRecord?
    @State var review = PendingReviewController()
    @State var movementToggles: [UUID: Bool] = [:]
    @State var amountInputs: [UUID: String] = [:]
    @State var showsApproved = false
    /// 3.1「其他 AI」: the shared flow, and the 3-second "已复制提示词" state.
    @State var otherAI = OtherAITranscription.shared
    @State var promptCopied: UUID?
    #if DEBUG
    @State var deleter = RawEntryBatchDeleter(persist: { try Stage11UITestSupport.persistDeletion($0) })
    @State var transcriber = Stage22UITestSupport.makeTranscriber() ?? DemoRecordingSupport.makeTranscriber()
        ?? RawEntryTranscriber.shared
    #else
    @State var deleter = RawEntryBatchDeleter()
    @State var transcriber = RawEntryTranscriber.shared
    #endif
    /// Progress of a run the system finishes after the app was relaunched (2.7).
    @State var backgroundProgress: (done: Int, total: Int)?

    var currentFilter: RawEntryHistoryFilter { showsApprovedOnly ? .approved : filter }

    var visibleRecords: [RawEntryHistoryRecord] {
        RawEntryHistoryPresentation.records(records, filter: currentFilter)
    }

    var isTranscribing: Bool { transcriptionTask != nil || transcriber.isProcessing }

    var selectedTranscriptionIDs: Set<UUID> {
        Set(visibleRecords.filter { selection.selectedIDs.contains($0.id) && $0.canTranscribe }.map(\.id))
    }

    var transcribableIDs: Set<UUID> {
        Set(visibleRecords.filter(\.canTranscribe).map(\.id))
    }

    func count(_ filter: RawEntryHistoryFilter) -> Int {
        records.filter { $0.filter == filter }.count
    }

    var body: some View {
        List {
            Section {
                if !showsApprovedOnly {
                    Picker("转录状态", selection: $filter) {
                        ForEach([RawEntryHistoryFilter.untranscribed, .pending]) { option in
                            let count = count(option)
                            Text(count == 0 ? option.title : "\(option.title) \(count)")
                                .accessibilityLabel(option.title)
                                .tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.large)
                    .disabled(deleter.isDeleting || isTranscribing)
                    .accessibilityIdentifier("rawEntryHistoryFilter")
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                }
            } footer: {
                if !loadFailed {
                    headerBar.padding(.top, showsApprovedOnly ? 0 : 8)
                }
            }

            if isTranscribing {
                Section {
                    HStack {
                        ProgressView()
                        Text("正在转录 \(transcriber.completedCount)/\(transcriber.totalCount)")
                            .accessibilityIdentifier("rawEntryTranscriptionProgress")
                        Spacer()
                        Button("停止转录", action: cancelTranscription)
                            .buttonStyle(.borderless)
                    }
                    .font(.subheadline)
                }
            } else if let progress = backgroundProgress {
                Section {
                    HStack {
                        ProgressView()
                        Text("正在后台转录 \(progress.done)/\(progress.total)")
                            .accessibilityIdentifier("rawEntryTranscriptionProgress")
                        Spacer()
                    }
                    .font(.subheadline)
                }
            }
            if let message = transcriber.message {
                Section {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("rawEntryTranscriptionMessage")
                }
            }

            if loadFailed {
                Section {
                    ContentUnavailableView {
                        Label("无法读取历史记录", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("请重试读取本机保存的原文。")
                    } actions: {
                        Button("重试读取", action: recoverAndLoad)
                    }
                }
                .listRowBackground(Color.clear)
            } else if visibleRecords.isEmpty {
                Section { emptyState }
                    .listRowBackground(Color.clear)
            } else {
                if let message = review.resultMessage, currentFilter == .pending {
                    Section {
                        Text(message).font(.subheadline)
                            .accessibilityIdentifier("pendingApprovalResult")
                    }
                }
                ForEach(visibleRecords) { record in
                    if currentFilter == .pending, let group = review.group(for: record.id) {
                        if selection.isSelecting && usesGroupSelection {
                            Section { pendingSelectCard(group) }
                        } else {
                            pendingCard(group)
                        }
                    } else {
                        Section {
                            recordCard(record)
                        }
                    }
                }
                if let note = footerNote {
                    Section {} footer: {
                        Text(note).frame(maxWidth: .infinity).multilineTextAlignment(.center)
                    }
                }
            }
        }
        .cardList()
        .accessibilityIdentifier("rawEntryHistoryList")
        .animation(.default, value: selection.isSelecting)
        .bottomActionBar(isPresented: !loadFailed) { bottomBar }
        .navigationTitle(showsApprovedOnly ? "已入账" : "历史记录")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selection.isSelecting {
                    Button("完成") {
                        selection.cancel()
                        dismissConfirmation()
                    }
                    .fontWeight(.semibold)
                    .tint(.primary)
                    .accessibilityIdentifier("rawEntryCancelSelection")
                } else {
                    Button("选择") { selection.begin() }
                        .tint(.primary)
                        .disabled(loadFailed || visibleRecords.isEmpty || isTranscribing)
                        .accessibilityIdentifier("rawEntrySelect")
                    if !showsApprovedOnly {
                        Menu {
                            Button { showsApproved = true } label: {
                                Label("查看已入账", systemImage: "checkmark.circle")
                            }
                            .accessibilityIdentifier("rawEntryShowApproved")
                        } label: {
                            Label("更多", systemImage: "ellipsis")
                        }
                        .tint(.primary)
                        .accessibilityIdentifier("rawEntryMore")
                    }
                }
            }
        }
        .navigationDestination(isPresented: $showsApproved) {
            RawEntryHistoryView(showsApprovedOnly: true)
        }
        .alert("删除所选记录？", isPresented: $showsDeleteConfirmation, presenting: pendingDeletion) { request in
            Button("取消", role: .cancel) { pendingDeletion = nil }
            Button("删除 \(request.count) 条原文", role: .destructive) {
                confirmDeletion(request)
            }
            .accessibilityIdentifier("rawEntryConfirmDelete")
        } message: { request in
            Text("将永久删除所选的 \(request.count) 条原文，此操作无法撤销。\n仅删除原文，不会删除已入账的交易；正在转录或有待确认结果的原文无法删除。")
        }
        .alert("无法删除记录", isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button("好", role: .cancel) { deleteError = nil }
        } message: {
            Text(deleteError ?? String(localized: "操作未完成，请重试。"))
        }
        .sheet(item: $review.editingSession, onDismiss: loadRecords) { session in
            CandidateEditorView(session: session)
        }
        .alert(review.pendingDiscard.count > 1 ? "确认这 \(review.pendingDiscard.count) 条无需入账？" : "确认此条无需入账？",
               isPresented: $review.showsDiscard) {
            Button("取消", role: .cancel) { review.cancelConfirmations() }
            Button("无需入账", role: .destructive) {
                review.discard(in: modelContext.container)
                selection.cancel()
                loadRecords()
            }
            .accessibilityIdentifier("pendingConfirmDiscard")
        } message: {
            Text("解析结果将不会入账。原文将移至“已入账”，并标记为“已处理，无需入账”，之后可单独删除。")
        }
        .alert("无法完成操作", isPresented: Binding(
            get: { review.errorMessage != nil }, set: { if !$0 { review.errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { review.errorMessage = nil; loadRecords() }
        } message: { Text(review.errorMessage ?? String(localized: "请重新读取后重试。")) }
        .sheet(item: $candidateSource, onDismiss: loadRecords) { source in
            NavigationStack { PendingCandidateDetailView(sourceID: source.id) }
        }
        .sheet(item: $recordSheet, onDismiss: runRecordSheetAction) { record in
            RawEntryRecordSheet(record: record,
                                actionsEnabled: record.canTranscribe && !isTranscribing && !deleter.isDeleting,
                                onEdited: loadRecords) {
                recordSheetAction = (record, $0)
            }
        }
        .sheet(item: $manualFillRecord, onDismiss: loadRecords) { record in
            NoteEntriesView(
                source: RawEntrySourceSnapshot(id: record.id, originalText: record.originalText,
                                               createdAt: record.createdAt),
                onSaved: loadRecords)
        }
        .task(id: review.lastApproval?.id) {
            guard let id = review.lastApproval?.id else { return }
            try? await Task.sleep(for: .seconds(CandidateReviewStore.undoWindow))
            review.expireUndo(id)
        }
        .onAppear {
            recoverAndLoad()
            if !showsApprovedOnly {
                otherAI.historyIsVisible = true
                openReviewIfAsked()
            }
        }
        .onDisappear {
            if !showsApprovedOnly { otherAI.historyIsVisible = false }
            review.cancelConfirmations()
            // 2.7: leaving the page no longer stops a running transcription.
            selection.cancel()
            dismissConfirmation()
        }
        .onChange(of: filter) { _, _ in
            selection.selectedIDs.removeAll()
            review.resultMessage = nil
            review.cancelConfirmations()
            loadRecords()
        }
        .onChange(of: scenePhase) { _, phase in
            review.cancelConfirmations()
            // 2.7: leaving the app or locking the screen no longer stops transcription;
            // the system background session keeps the requests running.
            if phase == .active { recoverAndLoad() }
        }
        .onChange(of: otherAI.opensReview) { _, _ in openReviewIfAsked() }
        .onChange(of: transcriber.completedCount) { _, _ in loadRecords() }
        .onReceive(NotificationCenter.default.publisher(for: RawEntryTranscriber.deliveryHandled)) { _ in loadRecords() }
    }

    // MARK: Loading, transcription, deletion

    func recoverAndLoad() {
        let container = modelContext.container
        Task {
            // Requests still running in the system must not be marked interrupted.
            await RawEntryTranscriber.refreshLiveBackgroundTokens()
            do {
                _ = try RawEntryTranscriber.recoverInterrupted(in: container)
                TranscriptionBatchStore.finishIfDone(in: container, notify: false)
                loadRecords()
            } catch {
                records = []
                loadFailed = true
            }
        }
    }

    /// 3.1: rows from「其他 AI」were added: show them under 待确认.
    func openReviewIfAsked() {
        guard !showsApprovedOnly, otherAI.opensReview else { return }
        otherAI.opensReview = false
        selection.cancel()
        filter = .pending
        loadRecords()
    }

    func startTranscription(_ ids: Set<UUID>) {
        guard !isTranscribing, !ids.isEmpty else { return }
        dismissConfirmation()
        selection.cancel()
        let container = modelContext.container
        transcriptionTask = Task {
            await transcriber.transcribe(ids: ids, in: container)
            transcriptionTask = nil
            loadRecords()
        }
    }

    /// Runs the record card's choice after the card has closed, so the next
    /// sheet or confirmation can appear.
    func runRecordSheetAction() {
        guard let pending = recordSheetAction else { return }
        recordSheetAction = nil
        switch pending.action {
        case .transcribe: startTranscription([pending.record.id])
        // The text may have been edited in the card (3.8): use the stored one.
        case .fillManually: manualFillRecord = records.first { $0.id == pending.record.id }
        case .delete: prepareDeletion(of: pending.record.id)
        }
    }

    func cancelTranscription() {
        transcriber.cancel()
        transcriptionTask?.cancel()
    }

    func loadRecords() {
        dismissConfirmation()
        do {
            records = try RawEntryHistoryReader.load(in: modelContext.container)
            loadFailed = false
            backgroundProgress = transcriber.isProcessing ? nil
                : TranscriptionBatchStore.progress(in: modelContext.container)
            // Group data is needed for the 待批准 cards; counts come from records.
            review.load(sourceIDs: RawEntryHistoryPresentation.records(records, filter: .pending).map(\.id),
                        in: modelContext.container)
            selection.reconcile(visibleIDs: usesGroupSelection ? Set(review.groups.map(\.sourceID))
                                                               : Set(visibleRecords.map(\.id)))
        } catch {
            records = []
            selection.selectedIDs.removeAll()
            loadFailed = true
        }
    }

    func dismissConfirmation() {
        showsDeleteConfirmation = false
        pendingDeletion = nil
    }

    /// Swipe deletion freezes exactly one visible ID and uses the same confirmation.
    func prepareDeletion(of id: UUID) {
        guard !deleter.isDeleting else { return }
        loadRecords()
        guard !loadFailed else { return }
        let request = RawEntryDeletionRequest(records: visibleRecords, selectedIDs: [id])
        guard request.count > 0 else { return }
        pendingDeletion = request
        showsDeleteConfirmation = true
    }

    func prepareDeletion() {
        guard !deleter.isDeleting else { return }
        // Refresh before freezing exactly the visible, explicitly selected IDs.
        loadRecords()
        guard !loadFailed else { return }
        let request = RawEntryDeletionRequest(records: visibleRecords, selectedIDs: selection.selectedIDs)
        guard request.count > 0 else { return }
        pendingDeletion = request
        showsDeleteConfirmation = true
    }

    func confirmDeletion(_ request: RawEntryDeletionRequest) {
        guard pendingDeletion?.id == request.id, !deleter.isDeleting else { return }
        // Consume the confirmation before writing, so queued taps cannot repeat it.
        pendingDeletion = nil
        do {
            if try deleter.delete(request, in: modelContext.container) {
                selection.cancel()
            }
        } catch {
            deleteError = (error as? LocalizedError)?.errorDescription ?? String(localized: "删除未完成，请重试。")
        }
        // Both success and failure reconcile against committed data, never an optimistic removal.
        loadRecords()
    }
}
