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
    #if DEBUG
    @State private var deleter = RawEntryBatchDeleter(persist: Stage11UITestSupport.persistDeletion)
    #else
    @State private var deleter = RawEntryBatchDeleter()
    #endif

    private var visibleRecords: [RawEntryHistoryRecord] {
        RawEntryHistoryPresentation.records(records, filter: filter)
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
            .disabled(deleter.isDeleting)
            .accessibilityIdentifier("rawEntryHistoryFilter")

            if !loadFailed {
                HStack {
                    Text("共 \(visibleRecords.count) 条记录")
                        .accessibilityIdentifier("rawEntryHistoryCount")
                    Spacer()
                    if selection.isSelecting {
                        Text("已选 \(selection.selectedIDs.count) 条")
                            .accessibilityIdentifier("rawEntrySelectionCount")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }

            if loadFailed {
                ContentUnavailableView {
                    Label("无法读取历史记录", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("请重试读取本机保存的原文。")
                } actions: {
                    Button("重试读取", action: loadRecords)
                }
            } else if visibleRecords.isEmpty {
                ContentUnavailableView(
                    filter == .untranscribed ? "暂无未转录记录" : "暂无已转录记录",
                    systemImage: "doc.text",
                    description: Text("这里只展示已保存的原文。")
                )
                .accessibilityIdentifier("rawEntryHistoryEmptyState")
            } else {
                List(selection: $selection.selectedIDs) {
                    ForEach(visibleRecords) { record in
                        recordSummary(record)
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
                        .disabled(loadFailed || visibleRecords.isEmpty)
                        .accessibilityIdentifier("rawEntrySelect")
                }
            }
            ToolbarItem(placement: .bottomBar) {
                if selection.isSelecting {
                    Button("删除", role: .destructive, action: prepareDeletion)
                        .disabled(selection.selectedIDs.isEmpty || loadFailed || deleter.isDeleting)
                        .accessibilityIdentifier("rawEntryDelete")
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
            Text("将永久删除选中的 \(request.count) 条原始记录。此操作无法撤销。\n仅删除原始文字记录，不会删除已生成的账本交易。")
        }
        .alert("无法删除记录", isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button("知道了", role: .cancel) { deleteError = nil }
        } message: {
            Text(deleteError ?? "请重试。")
        }
        .onAppear(perform: loadRecords)
        .onDisappear {
            selection.cancel()
            dismissConfirmation()
        }
        .onChange(of: filter) { _, _ in
            selection.selectedIDs.removeAll()
            loadRecords()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { loadRecords() }
        }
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
            Text(RawEntryHistoryPresentation.statusText(record.status))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("rawEntryHistoryRow")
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
