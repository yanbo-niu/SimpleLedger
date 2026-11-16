import SwiftData
import SwiftUI

/// 2.3 history: two segments (未转录 / 待批准); 已入账 opens from the "…" menu
/// as the same view with `showsApprovedOnly`.
struct RawEntryHistoryView: View {
    var showsApprovedOnly = false

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var filter: RawEntryHistoryFilter = .untranscribed
    @State private var records: [RawEntryHistoryRecord] = []
    @State private var loadFailed = false
    @State private var selection = RawEntryHistorySelection()
    @State private var pendingDeletion: RawEntryDeletionRequest?
    @State private var showsDeleteConfirmation = false
    @State private var deleteError: String?
    @State private var transcriptionTask: Task<Void, Never>?
    @State private var candidateSource: RawEntryHistoryRecord?
    @State private var review = PendingReviewController()
    @State private var movementToggles: [UUID: Bool] = [:]
    @State private var amountInputs: [UUID: String] = [:]
    @State private var showsApproved = false
    #if DEBUG
    @State private var deleter = RawEntryBatchDeleter(persist: { try Stage11UITestSupport.persistDeletion($0) })
    @State private var transcriber = Stage22UITestSupport.makeTranscriber() ?? RawEntryTranscriber.shared
    #else
    @State private var deleter = RawEntryBatchDeleter()
    @State private var transcriber = RawEntryTranscriber.shared
    #endif
    /// Progress of a run the system finishes after the app was relaunched (2.7).
    @State private var backgroundProgress: (done: Int, total: Int)?

    private var currentFilter: RawEntryHistoryFilter { showsApprovedOnly ? .approved : filter }

    private var visibleRecords: [RawEntryHistoryRecord] {
        RawEntryHistoryPresentation.records(records, filter: currentFilter)
    }

    private var isTranscribing: Bool { transcriptionTask != nil || transcriber.isProcessing }

    private var selectedTranscriptionIDs: Set<UUID> {
        Set(visibleRecords.filter { selection.selectedIDs.contains($0.id) && $0.canTranscribe }.map(\.id))
    }

    private var transcribableIDs: Set<UUID> {
        Set(visibleRecords.filter(\.canTranscribe).map(\.id))
    }

    private func count(_ filter: RawEntryHistoryFilter) -> Int {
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
            Text(deleteError ?? "操作未完成，请重试。")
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
        } message: { Text(review.errorMessage ?? "请重新读取后重试。") }
        .sheet(item: $candidateSource, onDismiss: loadRecords) { source in
            NavigationStack { PendingCandidateDetailView(sourceID: source.id) }
        }
        .task(id: review.lastApproval?.id) {
            guard let id = review.lastApproval?.id else { return }
            try? await Task.sleep(for: .seconds(6))
            review.expireUndo(id)
        }
        .onAppear(perform: recoverAndLoad)
        .onDisappear {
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
        .onChange(of: transcriber.completedCount) { _, _ in loadRecords() }
        .onReceive(NotificationCenter.default.publisher(for: RawEntryTranscriber.deliveryHandled)) { _ in loadRecords() }
    }

    // MARK: Header, footer, empty states

    private var footerNote: String? {
        guard !selection.isSelecting else {
            return usesGroupSelection ? "信息不完整的记录无法批量确认，请补充后再选择。" : nil
        }
        switch currentFilter {
        case .untranscribed: return "向左轻扫可转录或删除；如需批量处理，请轻点右上角的“选择”。"
        case .pending: return review.groups.isEmpty ? nil : "轻点任意一行可修改 · 向右轻扫确认 · 向左轻扫编辑或删除"
        case .approved: return "原文可单独删除，不影响账本中已入账的交易。"
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch currentFilter {
        case .untranscribed:
            ContentUnavailableView("暂无待转录记录", systemImage: "checkmark.circle",
                                   description: Text("在首页保存的原文将显示在这里。"))
                .accessibilityIdentifier("rawEntryHistoryEmptyState")
        case .pending:
            ContentUnavailableView("暂无待确认记录", systemImage: "tray",
                                   description: Text("AI 转录结果将显示在这里，确认后才会入账。"))
                .accessibilityIdentifier("rawEntryHistoryEmptyState")
        case .approved:
            ContentUnavailableView("暂无已入账记录", systemImage: "doc.text",
                                   description: Text("确认入账或标为无需入账的原文会出现在这里。"))
                .accessibilityIdentifier("rawEntryHistoryEmptyState")
        }
    }

    @ViewBuilder
    private var headerBar: some View {
        Group {
            if selection.isSelecting {
                if usesGroupSelection {
                    SelectAllBar(
                        selectedIDs: $selection.selectedIDs,
                        selectableIDs: Set(review.groups.map(\.sourceID)),
                        unit: "条",
                        isDisabled: isTranscribing,
                        countIdentifier: "rawEntrySelectionCount"
                    )
                } else {
                    SelectAllBar(
                        selectedIDs: $selection.selectedIDs,
                        selectableIDs: Set(visibleRecords.map(\.id)),
                        isDisabled: deleter.isDeleting || isTranscribing,
                        countIdentifier: "rawEntrySelectionCount"
                    )
                }
            } else {
                HStack {
                    Text("共 \(visibleRecords.count) 条")
                        .accessibilityIdentifier("rawEntryHistoryCount")
                    Spacer()
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .textCase(nil)
    }

    // MARK: Bottom bar

    @ViewBuilder
    private var bottomBar: some View {
        let ready = review.groups.filter(\.isApprovable)
        VStack(spacing: 10) {
            if let approval = review.lastApproval {
                undoToast(approval)
            }
            if selection.isSelecting {
                if usesGroupSelection { pendingSelectionBar } else { deleteAndTranscribeBar }
            } else if currentFilter == .untranscribed, !transcribableIDs.isEmpty, !isTranscribing {
                Button { startTranscription(transcribableIDs) } label: {
                    Label("全部转录（\(transcribableIDs.count)）", systemImage: "sparkles").primaryLabelFrame()
                }
                .primaryActionStyle()
                .accessibilityIdentifier("rawEntryTranscribeAll")
            } else if currentFilter == .pending, !ready.isEmpty {
                Button {
                    review.confirm(ready, in: modelContext.container)
                    loadRecords()
                } label: {
                    Label("确认全部（\(ready.count) 条）", systemImage: "checkmark").primaryLabelFrame()
                }
                .primaryActionStyle()
                .disabled(isTranscribing)
                .accessibilityIdentifier("pendingConfirmAll")
            }
        }
    }

    private func undoToast(_ approval: UndoableApproval) -> some View {
        HStack {
            Label("已入账 \(approval.transactionCount) 笔", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.primary)
            Spacer()
            Button("撤销") {
                review.undoLastApproval(in: modelContext.container)
                loadRecords()
            }
            .fontWeight(.semibold)
            .accessibilityIdentifier("pendingUndoApproval")
        }
        .font(.subheadline)
        .padding(.horizontal, 18)
        .frame(minHeight: 44)
        .glassEffect(.regular, in: .capsule)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pendingUndoToast")
    }

    private var pendingSelectionBar: some View {
        let selected = review.groups.filter { selection.selectedIDs.contains($0.sourceID) }
        let ready = selected.filter(\.isApprovable)
        let count = ready.reduce(0) { $0 + $1.candidateCount }
        return HStack(spacing: 12) {
            Button(role: .destructive) { review.prepareDiscard(selected) } label: {
                Image(systemName: "trash")
                    .font(.title3.weight(.medium))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .tint(.red)
            .disabled(selected.isEmpty || isTranscribing)
            .accessibilityLabel("无需入账")
            .accessibilityIdentifier("pendingDiscardSelected")

            Button {
                review.confirm(ready, in: modelContext.container)
                selection.cancel()
                loadRecords()
            } label: {
                Label("确认 \(ready.count) 条（\(count) 笔）", systemImage: "checkmark").primaryLabelFrame()
            }
            .primaryActionStyle()
            .disabled(ready.isEmpty || isTranscribing)
            .accessibilityIdentifier("pendingBatchApprove")
        }
    }

    private var deleteAndTranscribeBar: some View {
        HStack(spacing: 12) {
            Button(role: .destructive, action: prepareDeletion) {
                Image(systemName: "trash")
                    .font(.title3.weight(.medium))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .tint(.red)
            .disabled(selection.selectedIDs.isEmpty || deleter.isDeleting || isTranscribing)
            .accessibilityLabel("删除")
            .accessibilityIdentifier("rawEntryDelete")

            if currentFilter == .untranscribed {
                Button { startTranscription(selectedTranscriptionIDs) } label: {
                    Label("AI 转录 \(selectedTranscriptionIDs.count) 条", systemImage: "sparkles")
                        .primaryLabelFrame()
                }
                .primaryActionStyle()
                .disabled(selectedTranscriptionIDs.isEmpty || isTranscribing)
                .accessibilityIdentifier("rawEntryTranscribeSelected")
            } else {
                Spacer()
            }
        }
    }

    // MARK: Plain record cards (未转录, 已入账, legacy pending without a group)

    private func recordCard(_ record: RawEntryHistoryRecord) -> some View {
        let selected = selection.selectedIDs.contains(record.id)
        let oneLine = record.filter == .untranscribed
        return HStack(alignment: .top, spacing: 14) {
            if selection.isSelecting {
                SelectionCircle(state: selected ? .selected : .unselected)
                    .padding(.top, 1)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: record.originalText)
                    .font(.body)
                    .lineLimit(oneLine ? 1 : nil)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: !oneLine)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Text(RawEntryHistoryPresentation.friendlyTimeText(record.createdAt))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    statusBadge(record)
                }
                .font(.subheadline)
                if let problem = problemText(record) {
                    HStack(alignment: .firstTextBaseline) {
                        Label(problem, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                        Spacer(minLength: 8)
                        if record.canTranscribe && !selection.isSelecting {
                            Button("重试") { startTranscription([record.id]) }
                                .buttonStyle(.borderless)
                                .fontWeight(.semibold)
                                .disabled(isTranscribing)
                                .accessibilityIdentifier("rawEntryRetry")
                        }
                    }
                    .font(.subheadline)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { tap(record) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(record))
        .accessibilityValue("创建于 " + RawEntryHistoryPresentation.timestampText(record.createdAt))
        .accessibilityAddTraits(selection.isSelecting || record.candidateGroupID != nil ? .isButton : [])
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("rawEntryHistoryRow")
        .accessibilityActions {
            if record.canTranscribe && problemText(record) != nil && !selection.isSelecting {
                Button("重试") { startTranscription([record.id]) }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !selection.isSelecting && !isTranscribing && !deleter.isDeleting {
                if record.filter != .pending || review.group(for: record.id) == nil {
                    Button { prepareDeletion(of: record.id) } label: {
                        Label("删除", systemImage: "trash")
                    }
                    .tint(.red)
                    .accessibilityIdentifier("rawEntrySwipeDelete")
                }
                if record.canTranscribe {
                    Button { startTranscription([record.id]) } label: {
                        Label("转录", systemImage: "sparkles")
                    }
                    .tint(.blue)
                    .accessibilityIdentifier("rawEntryTranscribeSingle")
                }
            }
        }
    }

    @ViewBuilder
    private func statusBadge(_ record: RawEntryHistoryRecord) -> some View {
        switch record.filter {
        case .approved:
            if record.completedWithoutPosting {
                Text("已处理，无需入账").foregroundStyle(.secondary)
            } else {
                Label("已入账 \(record.postedTransactionCount) 笔", systemImage: "checkmark")
                    .foregroundStyle(.green)
            }
        case .pending:
            Text(record.displayStatus).foregroundStyle(.orange)
        case .untranscribed:
            if record.status == .processing {
                Text("处理中").foregroundStyle(.secondary)
            }
        }
    }

    private func problemText(_ record: RawEntryHistoryRecord) -> String? {
        guard record.status == .failed || record.errorMessage != nil, record.filter == .untranscribed else { return nil }
        // A run stopped by closing the app is unfinished, not a failure.
        let title = record.errorMessage == WorkflowRecovery.interruptedMessage ? "转录未完成" : "转录失败"
        return title + (record.errorMessage.map { "：" + $0 } ?? "")
    }

    private func accessibilityText(_ record: RawEntryHistoryRecord) -> String {
        var parts = [record.originalText, RawEntryHistoryPresentation.friendlyTimeText(record.createdAt), record.displayStatus]
        if let error = record.errorMessage { parts.append(error) }
        return parts.joined(separator: "，")
    }

    /// 待批准 switches to group selection only when it holds reviewable groups;
    /// older pending records without a group keep plain select/delete.
    private var usesGroupSelection: Bool { currentFilter == .pending && !review.groups.isEmpty }

    private func tap(_ record: RawEntryHistoryRecord) {
        if selection.isSelecting {
            guard !deleter.isDeleting, !isTranscribing else { return }
            if selection.selectedIDs.contains(record.id) { selection.selectedIDs.remove(record.id) }
            else { selection.selectedIDs.insert(record.id) }
        } else if record.candidateGroupID != nil, record.filter == .approved {
            candidateSource = record
        }
    }

    // MARK: 待批准 card

    @ViewBuilder
    private func pendingCard(_ group: PendingReviewGroup) -> some View {
        let snapshot = group.snapshot
        let items = review.fixItems(for: group)
        let incomplete = !group.isApprovable
        Section {
            VStack(alignment: .leading, spacing: 12) {
                // Original preview and its saved time.
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: "“\(snapshot.source.originalText)”")
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("rawEntryHistoryRow")
                        .accessibilityValue("创建于 " + RawEntryHistoryPresentation.timestampText(snapshot.source.createdAt))
                    Spacer(minLength: 4)
                    Text(RawEntryHistoryPresentation.friendlyTimeText(snapshot.source.createdAt))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("candidateSourceTimestamp")
                        .accessibilityValue(RawEntryHistoryPresentation.timestampText(snapshot.source.createdAt))
                }
                .font(.subheadline)

                if snapshot.candidates.isEmpty {
                    Text("未识别出交易。可手动添加，或确认此条无需入账。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(Array(snapshot.candidates.enumerated()), id: \.element.id) { index, candidate in
                    if index > 0 { Divider() }
                    candidateRow(candidate, index: index, group: group)
                }

                if movementsExpanded(group) {
                    movementBox(group)
                }

                let missing = items.reduce(0) { $0 + $1.count }
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    fixBox(item, prefix: index == 0 ? "待补充 \(missing) 项：" : nil, group: group)
                }

                HStack(spacing: 12) {
                    movementToggle(group)
                    Spacer(minLength: 8)
                    Button { review.add(to: group) } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("添加一笔")
                    .accessibilityIdentifier("candidateAdd")
                    Button {
                        review.confirm(group, in: modelContext.container)
                        loadRecords()
                    } label: {
                        Text(confirmTitle(snapshot)).font(.headline).padding(.horizontal, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .disabled(incomplete || isTranscribing)
                    .accessibilityIdentifier("candidateApprove")
                }
            }
            .padding(.vertical, 4)
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if group.isApprovable && !isTranscribing {
                    Button {
                        review.confirm(group, in: modelContext.container)
                        loadRecords()
                    } label: {
                        Label("确认", systemImage: "checkmark")
                    }
                    .tint(.blue)
                    .accessibilityIdentifier("pendingSwipeApprove")
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { review.prepareDiscard([group]) } label: {
                    Label("删除", systemImage: "trash")
                }
                .tint(.red)
                .accessibilityIdentifier("pendingSwipeDiscard")
                Button { review.editFirst(in: group) } label: {
                    Label("编辑", systemImage: "pencil")
                }
                .tint(.gray)
                .accessibilityIdentifier("pendingSwipeEdit")
            }
            .listRowBackground(
                RoundedRectangle(cornerRadius: AppStyle.cardRadius, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                    .overlay {
                        if incomplete {
                            RoundedRectangle(cornerRadius: AppStyle.cardRadius, style: .continuous)
                                .strokeBorder(Color.orange, lineWidth: 1.5)
                        }
                    }
            )
        } footer: {
            if let summary = group.aiSummary {
                Text(verbatim: "AI 理解：" + summary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("candidateAISummary")
            }
        }
    }

    private func confirmTitle(_ snapshot: PendingCandidateSnapshot) -> String {
        switch snapshot.candidates.count {
        case 0: "无需入账"
        case 1: "确认"
        default: "确认 \(snapshot.candidates.count) 笔"
        }
    }

    private func candidateRow(_ candidate: ParsedTransactionCandidate, index: Int,
                              group: PendingReviewGroup) -> some View {
        let missingAmount = candidate.actualAmountCents == nil
        return Button { review.edit(candidate, in: group) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: candidate.transactionDescription.isEmpty ? "未填写内容" : candidate.transactionDescription)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(CandidatePresentation.subtitle(candidate, names: review.accountNames))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(candidate.actualAmountCents.map { CandidatePresentation.cardAmount($0) } ?? "S$ ?")
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(missingAmount ? .orange : AmountStyle.color(candidate.actualAmountCents))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("candidateEdit\(index)")
    }

    // MARK: 账户变化 (collapsed by default; opens itself when it differs)

    private func movementsExpanded(_ group: PendingReviewGroup) -> Bool {
        let hasMovements = group.snapshot.candidates.contains { !$0.movements.isEmpty }
        guard hasMovements else { return false }
        return movementToggles[group.id] ?? group.snapshot.candidates.contains { CandidatePresentation.movementsDiffer($0) }
    }

    private func movementToggle(_ group: PendingReviewGroup) -> some View {
        let expanded = movementsExpanded(group)
        let candidates = group.snapshot.candidates
        let summary = candidates.count == 1 && !expanded
            ? CandidatePresentation.movementLines(candidates[0], names: review.accountNames).joined(separator: "，")
            : ""
        return Button {
            withAnimation { movementToggles[group.id] = !expanded }
        } label: {
            HStack(spacing: 4) {
                Text("账户变化")
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold))
                if !summary.isEmpty {
                    Text("· " + summary).monospacedDigit().lineLimit(1)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!candidates.contains { !$0.movements.isEmpty })
        .accessibilityIdentifier("candidateMovements0")
    }

    private func movementBox(_ group: PendingReviewGroup) -> some View {
        let differs = group.snapshot.candidates.contains { CandidatePresentation.movementsDiffer($0) }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(group.snapshot.candidates.enumerated()), id: \.element.id) { index, candidate in
                ForEach(Array(candidate.movements.enumerated()), id: \.offset) { _, movement in
                    Button { review.edit(candidate, in: group) } label: {
                        HStack {
                            Text(movement.accountID.map { review.accountNames[$0] ?? "账户不可用" } ?? "账户待选择")
                            Spacer()
                            Text(movement.deltaCents.map { AmountStyle.compact($0) } ?? "金额待补充")
                                .monospacedDigit()
                        }
                        .foregroundStyle(.primary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("candidateMovementLine\(index)")
                }
            }
            if differs && movementToggles[group.id] == nil {
                Text("实际收支与账户变化金额不同，已展开显示")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Inline fixes

    @ViewBuilder
    private func fixBox(_ item: PendingFixItem, prefix: String?, group: PendingReviewGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text((prefix ?? "") + item.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            switch item {
            case .amount(let candidateID, _):
                HStack(spacing: 10) {
                    TextField("S$ 0.00", text: Binding(
                        get: { amountInputs[candidateID] ?? "" },
                        set: { amountInputs[candidateID] = $0 }))
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Color(.systemBackground).opacity(0.6),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityIdentifier("pendingAmountField")
                    Button("完成") {
                        review.fillAmount(amountInputs[candidateID] ?? "", candidateID: candidateID,
                                          in: group, container: modelContext.container)
                        amountInputs[candidateID] = nil
                        loadRecords()
                    }
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
                    .disabled((amountInputs[candidateID] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("pendingAmountDone")
                }
            case .account(let candidateID):
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(review.accountOrder, id: \.self) { id in
                            accountChip(review.accountNames[id] ?? "账户", id: id, candidateID: candidateID, group: group)
                        }
                        accountChip("未指定", id: nil, candidateID: candidateID, group: group)
                    }
                }
                .scrollClipDisabled()
            case .doubts(let candidateID, _):
                HStack {
                    Button("修改") { review.edit(candidateID: candidateID, in: group) }
                    Spacer()
                    Button("确认无误") {
                        review.acknowledge(candidateID: candidateID, in: group, container: modelContext.container)
                        loadRecords()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("pendingAcknowledge")
                }
                .buttonStyle(.borderless)
            case .other(let candidateID, _):
                Button("补充") { review.edit(candidateID: candidateID, in: group) }
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
            case .groupDoubts:
                HStack {
                    Button("添加一笔") { review.add(to: group) }
                    Spacer()
                    Button("确认无误") {
                        review.acknowledgeGroup(group, in: modelContext.container)
                        loadRecords()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("candidateResolveGroup")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func accountChip(_ name: String, id: UUID?, candidateID: UUID, group: PendingReviewGroup) -> some View {
        Button(name) {
            review.chooseAccount(id, candidateID: candidateID, in: group, container: modelContext.container)
            loadRecords()
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(.primary)
        .accessibilityIdentifier("pendingAccountChip")
    }

    // MARK: 待批准 selection card

    private func pendingSelectCard(_ group: PendingReviewGroup) -> some View {
        let snapshot = group.snapshot
        let selected = selection.selectedIDs.contains(group.sourceID)
        let meta = ["\(snapshot.candidates.count) 笔",
                    RawEntryHistoryPresentation.friendlyTimeText(snapshot.source.createdAt)]
            .joined(separator: " · ")
        return HStack(alignment: .top, spacing: 14) {
            SelectionCircle(state: selected ? .selected : (group.isApprovable ? .unselected : .unavailable))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: CandidatePresentation.groupTitle(snapshot))
                        .font(.headline)
                        .foregroundStyle(group.isApprovable ? .primary : .secondary)
                    Spacer(minLength: 8)
                    if let total = CandidatePresentation.groupTotal(snapshot) {
                        Text(CandidatePresentation.cardAmount(total))
                            .font(.title3.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(group.isApprovable ? AmountStyle.color(total) : .secondary)
                    }
                }
                if let reason = group.blockReason {
                    Text("\(meta) · \(reason)，不能批量确认")
                        .font(.subheadline).foregroundStyle(.orange)
                } else {
                    Text(meta).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isTranscribing else { return }
            // Incomplete groups can still be selected for 不入账, never confirmed.
            if selected { selection.selectedIDs.remove(group.sourceID) }
            else { selection.selectedIDs.insert(group.sourceID) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CandidatePresentation.groupTitle(snapshot) + "，"
                            + (group.blockReason.map { $0 + "，不能批量确认" } ?? meta))
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("pendingGroupCard")
    }

    // MARK: Loading, transcription, deletion

    private func recoverAndLoad() {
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

    private func startTranscription(_ ids: Set<UUID>) {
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

    private func cancelTranscription() {
        transcriber.cancel()
        transcriptionTask?.cancel()
    }

    private func loadRecords() {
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

    private func dismissConfirmation() {
        showsDeleteConfirmation = false
        pendingDeletion = nil
    }

    /// Swipe deletion freezes exactly one visible ID and uses the same confirmation.
    private func prepareDeletion(of id: UUID) {
        guard !deleter.isDeleting else { return }
        loadRecords()
        guard !loadFailed else { return }
        let request = RawEntryDeletionRequest(records: visibleRecords, selectedIDs: [id])
        guard request.count > 0 else { return }
        pendingDeletion = request
        showsDeleteConfirmation = true
    }

    private func prepareDeletion() {
        guard !deleter.isDeleting else { return }
        // Refresh before freezing exactly the visible, explicitly selected IDs.
        loadRecords()
        guard !loadFailed else { return }
        let request = RawEntryDeletionRequest(records: visibleRecords, selectedIDs: selection.selectedIDs)
        guard request.count > 0 else { return }
        pendingDeletion = request
        showsDeleteConfirmation = true
    }

    private func confirmDeletion(_ request: RawEntryDeletionRequest) {
        guard pendingDeletion?.id == request.id, !deleter.isDeleting else { return }
        // Consume the confirmation before writing, so queued taps cannot repeat it.
        pendingDeletion = nil
        do {
            if try deleter.delete(request, in: modelContext.container) {
                selection.cancel()
            }
        } catch {
            deleteError = (error as? LocalizedError)?.errorDescription ?? "删除未完成，请重试。"
        }
        // Both success and failure reconcile against committed data, never an optimistic removal.
        loadRecords()
    }
}
