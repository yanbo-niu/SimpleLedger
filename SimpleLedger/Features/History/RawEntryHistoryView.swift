import SwiftData
import SwiftUI

struct RawEntryHistoryView: View {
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
    #if DEBUG
    @State private var deleter = RawEntryBatchDeleter(persist: { try Stage11UITestSupport.persistDeletion($0) })
    @State private var transcriber = Stage22UITestSupport.makeTranscriber() ?? RawEntryTranscriber()
    #else
    @State private var deleter = RawEntryBatchDeleter()
    @State private var transcriber = RawEntryTranscriber()
    #endif

    private var visibleRecords: [RawEntryHistoryRecord] {
        RawEntryHistoryPresentation.records(records, filter: filter)
    }

    private var isTranscribing: Bool { transcriptionTask != nil || transcriber.isProcessing }

    private var selectedTranscriptionIDs: Set<UUID> {
        Set(visibleRecords.filter { selection.selectedIDs.contains($0.id) && $0.canTranscribe }.map(\.id))
    }

    private func count(_ filter: RawEntryHistoryFilter) -> Int {
        records.filter { $0.filter == filter }.count
    }

    var body: some View {
        List {
            Section {
                Picker("转录状态", selection: $filter) {
                    ForEach(RawEntryHistoryFilter.allCases) { option in
                        let count = count(option)
                        Text(option == .approved || count == 0 ? option.rawValue : "\(option.rawValue) \(count)")
                            .accessibilityLabel(option.rawValue)
                            .tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.large)
                .disabled(deleter.isDeleting || isTranscribing)
                .accessibilityIdentifier("rawEntryHistoryFilter")
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            } footer: {
                if !loadFailed {
                    headerBar.padding(.top, 8)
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
                Section {
                    ContentUnavailableView(
                        "暂无\(filter.rawValue)记录",
                        systemImage: "doc.text",
                        description: Text("这里只展示已保存的原文。")
                    )
                    .accessibilityIdentifier("rawEntryHistoryEmptyState")
                }
                .listRowBackground(Color.clear)
            } else {
                if let message = review.resultMessage, filter == .pending {
                    Section {
                        Text(message).font(.subheadline)
                            .accessibilityIdentifier("pendingApprovalResult")
                    }
                }
                ForEach(visibleRecords) { record in
                    if filter == .pending, usesGroupSelection, let group = review.group(for: record.id) {
                        if selection.isSelecting {
                            Section { pendingGroupCard(group, record: record) }
                        } else {
                            pendingReview(group, record: record)
                        }
                    } else {
                        Section {
                            recordCard(record)
                        } footer: {
                            if record.id == visibleRecords.last?.id, let note = footerNote {
                                Text(note).padding(.top, 4)
                            }
                        }
                    }
                }
                if usesGroupSelection, selection.isSelecting {
                    Section {} footer: {
                        Text("不选择时，也可以在列表里左滑一组原文，直接批准这一组。")
                    }
                }
            }
        }
        .cardList()
        .accessibilityIdentifier("rawEntryHistoryList")
        .animation(.default, value: selection.isSelecting)
        .bottomActionBar(isPresented: selection.isSelecting && !loadFailed) { selectionBar }
        .navigationTitle("历史记录")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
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
                }
            }
        }
        .alert("删除所选记录？", isPresented: $showsDeleteConfirmation, presenting: pendingDeletion) { request in
            Button("取消", role: .cancel) { pendingDeletion = nil }
            Button("删除 \(request.count) 条记录", role: .destructive) {
                confirmDeletion(request)
            }
            .accessibilityIdentifier("rawEntryConfirmDelete")
        } message: { request in
            Text("将永久删除选中的 \(request.count) 条原始记录。此操作无法撤销。\n仅删除原始文字记录，不会删除已生成的账本交易。正在转录或有待确认候选的原文不可删除。")
        }
        .alert("无法删除记录", isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button("知道了", role: .cancel) { deleteError = nil }
        } message: {
            Text(deleteError ?? "请重试。")
        }
        .sheet(item: $review.editingSession, onDismiss: loadRecords) { session in
            CandidateEditorView(session: session)
        }
        .alert("确认处理这组候选？", isPresented: $review.showsApproval, presenting: review.pendingApproval) { request in
            Button("继续检查", role: .cancel) { review.pendingApproval = nil }
                .accessibilityIdentifier("candidateCancelApproval")
            Button(request.count == 0 ? "确认无需入账" : "确认批准 \(request.count) 笔") {
                review.approve(request, in: modelContext.container)
                loadRecords()
            }
            .accessibilityIdentifier("candidateConfirmApproval")
        } message: { request in
            Text(request.count == 0
                 ? "确认本条原文无需生成交易？处理结果会保存到本机，不会创建零金额交易。"
                 : "请确认已逐笔核对全部 \(request.count) 笔候选。批准成功后才会创建正式交易，并更新账户余额与个人收支。")
        }
        .alert("批准所选的组？", isPresented: $review.showsBatchApproval, presenting: review.pendingBatch) { batch in
            Button("继续检查", role: .cancel) { review.pendingBatch = nil }
            Button("确认批准 \(batch.groupCount) 组（\(batch.candidateCount) 笔）") {
                review.approveBatch(batch, in: modelContext.container)
                selection.cancel()
                loadRecords()
            }
            .accessibilityIdentifier("pendingConfirmBatchApproval")
        } message: { batch in
            Text("请确认已逐笔核对这 \(batch.groupCount) 组共 \(batch.candidateCount) 笔候选。每组单独入账：成功的组创建正式交易并更新余额与个人收支，未成功的组保持待确认。")
        }
        .alert("删除这笔候选？", isPresented: $review.showsDeletion, presenting: review.pendingDeletion) { request in
            Button("取消", role: .cancel) { review.pendingDeletion = nil }
            Button("删除候选", role: .destructive) {
                review.remove(request, in: modelContext.container)
                loadRecords()
            }
            .accessibilityIdentifier("candidateConfirmDelete")
        } message: { request in
            Text("将删除“\(request.description)”。原文和其他候选会保留，不影响正式账本。")
        }
        .alert("整组疑问已解决？", isPresented: $review.showsResolution) {
            Button("继续检查", role: .cancel) { review.resolution = nil }
            Button("确认已解决") {
                review.resolve(in: modelContext.container)
                loadRecords()
            }
            .accessibilityIdentifier("candidateConfirmResolveGroup")
        } message: {
            Text("请先核对原文并补齐遗漏候选、删除错误项或修正内容。确认后仍须单独批准整组，逐笔未解决的问题仍会阻止入账。")
        }
        .alert("无法完成操作", isPresented: Binding(
            get: { review.errorMessage != nil }, set: { if !$0 { review.errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { review.errorMessage = nil; loadRecords() }
        } message: { Text(review.errorMessage ?? "请重新读取后重试。") }
        .sheet(item: $candidateSource, onDismiss: loadRecords) { source in
            NavigationStack { PendingCandidateDetailView(sourceID: source.id) }
        }
        .onAppear(perform: recoverAndLoad)
        .onDisappear {
            review.cancelConfirmations()
            cancelTranscription()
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
            if phase == .active { recoverAndLoad() }
            else { cancelTranscription() }
        }
        .onChange(of: transcriber.completedCount) { _, _ in loadRecords() }
    }

    private var footerNote: String? {
        switch filter {
        case .untranscribed: selection.isSelecting ? nil : "左滑一条可以直接转录或删除；要一次处理多条，点右上角「选择」。"
        case .pending: nil
        case .approved: "原文可以单独删除，删除不会影响账本里已经入账的交易。"
        }
    }

    @ViewBuilder
    private var headerBar: some View {
        Group {
            if selection.isSelecting {
                if usesGroupSelection {
                    SelectAllBar(
                        selectedIDs: $selection.selectedIDs,
                        selectableIDs: approvableIDs,
                        unit: "组",
                        totalSuffix: "可批准",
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

    @ViewBuilder
    private var selectionBar: some View {
        if usesGroupSelection {
            let groups = review.groups.filter { selection.selectedIDs.contains($0.sourceID) && $0.isApprovable }
            let count = groups.reduce(0) { $0 + $1.snapshot.candidates.count }
            Button { review.prepareBatch(sourceIDs: groups.map(\.sourceID), in: modelContext.container) } label: {
                Label("批准 \(groups.count) 组（\(count) 笔）", systemImage: "checkmark")
                    .primaryLabelFrame()
            }
            .primaryActionStyle()
            .disabled(groups.isEmpty || isTranscribing)
            .accessibilityIdentifier("pendingBatchApprove")
        } else {
            deleteAndTranscribeBar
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

            if filter == .untranscribed {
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

    private func recordCard(_ record: RawEntryHistoryRecord) -> some View {
        let selected = selection.selectedIDs.contains(record.id)
        return HStack(alignment: .top, spacing: 14) {
            if selection.isSelecting {
                SelectionCircle(state: selected ? .selected : .unselected)
                    .padding(.top, 1)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: record.originalText)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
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
                    Label(problem, systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(.red)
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
                        Label("AI 转录", systemImage: "sparkles")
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
        return "转录失败" + (record.errorMessage.map { "：" + $0 } ?? "")
    }

    private func accessibilityText(_ record: RawEntryHistoryRecord) -> String {
        var parts = [record.originalText, RawEntryHistoryPresentation.friendlyTimeText(record.createdAt), record.displayStatus]
        if let error = record.errorMessage { parts.append(error) }
        return parts.joined(separator: "，")
    }

    private var approvableIDs: Set<UUID> {
        Set(review.groups.filter(\.isApprovable).map(\.sourceID))
    }

    /// The 待确认 tab switches to group approval only when it holds reviewable
    /// groups; older pending records without a group keep plain select/delete.
    private var usesGroupSelection: Bool { filter == .pending && !review.groups.isEmpty }

    private func tap(_ record: RawEntryHistoryRecord) {
        if selection.isSelecting {
            guard !deleter.isDeleting, !isTranscribing else { return }
            if selection.selectedIDs.contains(record.id) { selection.selectedIDs.remove(record.id) }
            else { selection.selectedIDs.insert(record.id) }
        } else if record.candidateGroupID != nil, record.filter == .approved {
            candidateSource = record
        }
    }

    // MARK: 待确认 inline review

    @ViewBuilder
    private func pendingReview(_ group: PendingReviewGroup, record: RawEntryHistoryRecord) -> some View {
        let snapshot = group.snapshot
        Section {
            Text(verbatim: snapshot.source.originalText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("rawEntryHistoryRow")
                .accessibilityValue("创建于 " + RawEntryHistoryPresentation.timestampText(snapshot.source.createdAt))
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button { review.prepareApproval(group, in: modelContext.container) } label: {
                        Label("批准", systemImage: "checkmark")
                    }
                    .tint(.blue)
                    .accessibilityIdentifier("pendingSwipeApprove")
                }
        } header: {
            Text("原文 · " + RawEntryHistoryPresentation.friendlyTimeText(snapshot.source.createdAt))
                .textCase(nil)
                .accessibilityIdentifier("candidateSourceTimestamp")
                .accessibilityValue(RawEntryHistoryPresentation.timestampText(snapshot.source.createdAt))
        } footer: {
            if let summary = group.aiSummary {
                Text(verbatim: "AI 理解：" + summary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("candidateAISummary")
            }
        }

        if !snapshot.ambiguities.isEmpty {
            Section("整组待补充或复核") {
                ForEach(Array(snapshot.ambiguities.enumerated()), id: \.offset) { _, reason in
                    Text(verbatim: reason).foregroundStyle(.orange)
                }
                Button("确认已解决整组疑问") { review.prepareResolution(group) }
                    .accessibilityIdentifier("candidateResolveGroup")
            }
        }

        if snapshot.candidates.isEmpty {
            Section {
                Text("目前没有交易候选。可添加遗漏项，或明确确认本条原文无需入账。")
                    .foregroundStyle(.secondary)
            }
        }

        ForEach(Array(snapshot.candidates.enumerated()), id: \.element.id) { index, candidate in
            Section {
                candidateRows(candidate, index: index, group: group)
            } header: {
                HStack {
                    Text("候选\(CandidatePresentation.ordinal(index + 1))")
                    Spacer()
                    if CandidatePresentation.needsSupplement(candidate) {
                        Text("需要补充").foregroundStyle(.orange)
                    }
                }
                .textCase(nil)
            }
        }

        Section {
            Button { review.add(to: group) } label: {
                Label("添加候选", systemImage: "plus.circle.fill")
            }
            .accessibilityIdentifier("candidateAdd")
        }

        Section {
            Button { review.prepareApproval(group, in: modelContext.container) } label: {
                Text(snapshot.candidates.isEmpty ? "确认无需入账" : "批准这 \(snapshot.candidates.count) 笔")
                    .primaryLabelFrame()
            }
            .primaryActionStyle()
            .disabled(isTranscribing)
            .accessibilityIdentifier("candidateApprove")
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } footer: {
            Text(([group.blockReason.map { $0 + "后才能批准" }, "共 \(snapshot.candidates.count) 笔候选", "修改会自动保存"]
                    .compactMap { $0 }).joined(separator: " · "))
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("candidateCount")
        }
    }

    @ViewBuilder
    private func candidateRows(_ candidate: ParsedTransactionCandidate, index: Int,
                               group: PendingReviewGroup) -> some View {
        Button { review.edit(candidate, in: group) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: candidate.transactionDescription.isEmpty ? "未命名" : candidate.transactionDescription)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(CandidatePresentation.subtitle(candidate))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(candidate.actualAmountCents.map(AmountStyle.compact) ?? "待补充")
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(candidate.actualAmountCents == nil ? .orange : AmountStyle.color(candidate.actualAmountCents))
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("candidateEdit\(index)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { review.prepareDeletion(candidate, in: group) } label: {
                Label("删除", systemImage: "trash")
            }
            .accessibilityIdentifier("candidateDelete\(index)")
        }

        Button { review.edit(candidate, in: group) } label: {
            HStack {
                Text("账户变化").foregroundStyle(.primary)
                Spacer()
                if let text = CandidatePresentation.movementText(candidate, names: review.accountNames) {
                    Text(text).foregroundStyle(.secondary).monospacedDigit()
                } else {
                    Text("请选择").foregroundStyle(.orange)
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("candidateMovements\(index)")

        ForEach(Array(candidate.ambiguities.enumerated()), id: \.offset) { _, reason in
            Label(reason, systemImage: "exclamationmark.circle")
                .font(.subheadline)
                .foregroundStyle(.orange)
        }
    }

    private func pendingGroupCard(_ group: PendingReviewGroup, record: RawEntryHistoryRecord) -> some View {
        let snapshot = group.snapshot
        let selected = selection.selectedIDs.contains(group.sourceID)
        let meta = ["\(snapshot.candidates.count) 笔",
                    CandidatePresentation.groupPaymentText(snapshot, names: review.accountNames),
                    RawEntryHistoryPresentation.friendlyTimeText(snapshot.source.createdAt)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(alignment: .top, spacing: 14) {
            SelectionCircle(state: group.isApprovable ? (selected ? .selected : .unselected) : .unavailable)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: CandidatePresentation.groupTitle(snapshot))
                        .font(.headline)
                        .foregroundStyle(group.isApprovable ? .primary : .secondary)
                    Spacer(minLength: 8)
                    if let total = CandidatePresentation.groupTotal(snapshot) {
                        Text(AmountStyle.compact(total))
                            .font(.title3.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(group.isApprovable ? AmountStyle.color(total) : .secondary)
                    }
                }
                if let reason = group.blockReason {
                    Text("\(snapshot.candidates.count) 笔 · \(reason)，不能批量批准")
                        .font(.subheadline).foregroundStyle(.orange)
                } else {
                    Text(meta).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            guard group.isApprovable, !isTranscribing else { return }
            if selected { selection.selectedIDs.remove(group.sourceID) }
            else { selection.selectedIDs.insert(group.sourceID) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CandidatePresentation.groupTitle(snapshot) + "，" + (group.blockReason ?? meta))
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("pendingGroupCard")
    }

    private func recoverAndLoad() {
        do {
            _ = try RawEntryTranscriber.recoverInterrupted(in: modelContext.container)
            loadRecords()
        } catch {
            records = []
            loadFailed = true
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
            if filter == .pending {
                review.load(sourceIDs: visibleRecords.map(\.id), in: modelContext.container)
            }
            selection.reconcile(visibleIDs: usesGroupSelection ? approvableIDs : Set(visibleRecords.map(\.id)))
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
            deleteError = (error as? LocalizedError)?.errorDescription ?? "删除失败，请重试。"
        }
        // Both success and failure reconcile against committed data, never an optimistic removal.
        loadRecords()
    }
}
