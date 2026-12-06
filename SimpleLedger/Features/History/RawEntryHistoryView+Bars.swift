import SwiftData
import SwiftUI

extension RawEntryHistoryView {
    // MARK: Header, footer, empty states

    var footerNote: String? {
        guard !selection.isSelecting else {
            return usesGroupSelection ? String(localized: "信息不完整的记录无法批量确认，请补充后再选择。") : nil
        }
        switch currentFilter {
        case .untranscribed: return String(localized: "轻点一条看完整原文 · 左滑可自己填、转录或删除\n点「选择」可批量处理")
        case .pending: return review.groups.isEmpty ? nil : String(localized: "轻点任意一行可修改 · 向右轻扫确认 · 向左轻扫编辑或删除")
        case .approved: return String(localized: "原文可单独删除，不影响账本中已入账的交易。")
        }
    }

    @ViewBuilder
    var emptyState: some View {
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
    var headerBar: some View {
        Group {
            if selection.isSelecting {
                if usesGroupSelection {
                    SelectAllBar(
                        selectedIDs: $selection.selectedIDs,
                        selectableIDs: Set(review.groups.map(\.sourceID)),
                        unit: String(localized: "条"),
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
    var bottomBar: some View {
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

    func undoToast(_ approval: UndoableApproval) -> some View {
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

    var pendingSelectionBar: some View {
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

    var deleteAndTranscribeBar: some View {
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
}
