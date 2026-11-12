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
                ForEach(visibleRecords) { record in
                    Section {
                        recordCard(record)
                    } footer: {
                        if record.id == visibleRecords.last?.id, let note = footerNote {
                            Text(note).padding(.top, 4)
                        }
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
        .sheet(item: $candidateSource, onDismiss: loadRecords) { source in
            NavigationStack { PendingCandidateDetailView(sourceID: source.id) }
        }
        .onAppear(perform: recoverAndLoad)
        .onDisappear {
            cancelTranscription()
            selection.cancel()
            dismissConfirmation()
        }
        .onChange(of: filter) { _, _ in
            selection.selectedIDs.removeAll()
            loadRecords()
        }
        .onChange(of: scenePhase) { _, phase in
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
                SelectAllBar(
                    selectedIDs: $selection.selectedIDs,
                    selectableIDs: Set(visibleRecords.map(\.id)),
                    isDisabled: deleter.isDeleting || isTranscribing,
                    countIdentifier: "rawEntrySelectionCount"
                )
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

    private var selectionBar: some View {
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
                if record.filter != .pending {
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

    private func tap(_ record: RawEntryHistoryRecord) {
        if selection.isSelecting {
            guard !deleter.isDeleting, !isTranscribing else { return }
            if selection.selectedIDs.contains(record.id) { selection.selectedIDs.remove(record.id) }
            else { selection.selectedIDs.insert(record.id) }
        } else if record.candidateGroupID != nil {
            candidateSource = record
        }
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
            selection.reconcile(visibleIDs: Set(visibleRecords.map(\.id)))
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
