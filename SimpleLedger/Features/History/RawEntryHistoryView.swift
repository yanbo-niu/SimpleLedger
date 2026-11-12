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

    var body: some View {
        VStack(spacing: 0) {
            Picker("转录状态", selection: $filter) {
                ForEach(RawEntryHistoryFilter.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .padding()
            .disabled(deleter.isDeleting || isTranscribing)
            .accessibilityIdentifier("rawEntryHistoryFilter")

            if !loadFailed {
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
                            Text("共 \(visibleRecords.count) 条记录")
                                .accessibilityIdentifier("rawEntryHistoryCount")
                            Spacer()
                        }
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            if let explanation = filter.explanation {
                Text(explanation)
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal).padding(.bottom, 8)
            }

            if isTranscribing {
                HStack {
                    ProgressView()
                    Text("正在转录 \(transcriber.completedCount)/\(transcriber.totalCount)")
                        .accessibilityIdentifier("rawEntryTranscriptionProgress")
                    Spacer()
                    Button("停止转录", action: cancelTranscription)
                }
                .font(.footnote)
                .padding(.horizontal)
            }
            if let message = transcriber.message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal).padding(.bottom, 8)
                    .accessibilityIdentifier("rawEntryTranscriptionMessage")
            }

            if loadFailed {
                ContentUnavailableView {
                    Label("无法读取历史记录", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("请重试读取本机保存的原文。")
                } actions: {
                    Button("重试读取", action: recoverAndLoad)
                }
            } else if visibleRecords.isEmpty {
                ContentUnavailableView(
                    "暂无\(filter.rawValue)记录",
                    systemImage: "doc.text",
                    description: Text("这里只展示已保存的原文。")
                )
                .accessibilityIdentifier("rawEntryHistoryEmptyState")
            } else {
                List(selection: $selection.selectedIDs) {
                    ForEach(visibleRecords) { record in
                        VStack(alignment: .leading, spacing: 8) {
                            recordSummary(record)
                            if !selection.isSelecting {
                                if record.canTranscribe {
                                    Button("AI 转录") { startTranscription([record.id]) }
                                        .buttonStyle(.borderless)
                                        .disabled(isTranscribing)
                                        .accessibilityIdentifier("rawEntryTranscribeSingle")
                                }
                                if record.candidateGroupID != nil {
                                    Button(record.filter == .approved ? "查看处理结果" : "查看待确认候选") { candidateSource = record }
                                        .buttonStyle(.borderless)
                                        .accessibilityIdentifier("rawEntryViewCandidates")
                                }
                            }
                        }
                        .tag(record.id)
                    }
                }
                .environment(\.editMode, .constant(selection.isSelecting ? .active : .inactive))
                .accessibilityIdentifier("rawEntryHistoryList")
            }
        }
        .navigationTitle("历史记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if selection.isSelecting {
                    Button("取消") {
                        selection.cancel()
                        dismissConfirmation()
                    }
                    .accessibilityIdentifier("rawEntryCancelSelection")
                } else {
                    Button("选择") { selection.begin() }
                        .disabled(loadFailed || visibleRecords.isEmpty || isTranscribing)
                        .accessibilityIdentifier("rawEntrySelect")
                }
            }
            ToolbarItem(placement: .bottomBar) {
                if selection.isSelecting {
                    HStack {
                        if filter == .untranscribed {
                            Button("AI 转录") { startTranscription(selectedTranscriptionIDs) }
                                .disabled(selectedTranscriptionIDs.isEmpty || isTranscribing || loadFailed)
                                .accessibilityIdentifier("rawEntryTranscribeSelected")
                            Spacer()
                        }
                        Button("删除", role: .destructive, action: prepareDeletion)
                            .disabled(selection.selectedIDs.isEmpty || loadFailed || deleter.isDeleting || isTranscribing)
                            .accessibilityIdentifier("rawEntryDelete")
                    }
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

    private func recordSummary(_ record: RawEntryHistoryRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if selection.isSelecting {
                Text(verbatim: record.originalText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(verbatim: record.originalText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Text(RawEntryHistoryPresentation.timestampText(record.createdAt))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(record.displayStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let error = record.errorMessage {
                Text(verbatim: error).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("rawEntryHistoryRow")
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
