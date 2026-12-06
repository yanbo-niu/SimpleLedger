import SwiftData
import SwiftUI

extension RawEntryHistoryView {
    // MARK: Plain record cards (未转录, 已入账, legacy pending without a group)

    func recordCard(_ record: RawEntryHistoryRecord) -> some View {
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
                            Button("自己填") { manualFillRecord = record }
                                .buttonStyle(.borderless)
                                .fontWeight(.semibold)
                                .disabled(isTranscribing)
                                .accessibilityIdentifier("rawEntryRetryManualFill")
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
        .accessibilityValue(String(localized: "创建于 \(RawEntryHistoryPresentation.timestampText(record.createdAt))"))
        .accessibilityAddTraits(selection.isSelecting || record.candidateGroupID != nil
                                || record.filter == .untranscribed ? .isButton : [])
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("rawEntryHistoryRow")
        .accessibilityActions {
            if record.canTranscribe && problemText(record) != nil && !selection.isSelecting {
                Button("重试") { startTranscription([record.id]) }
            }
            if record.canTranscribe && !selection.isSelecting && !isTranscribing {
                Button("自己填") { manualFillRecord = record }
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
                    // 3.0（2026-11-29）：按原文自己填，不经过 AI；排在最左。
                    Button { manualFillRecord = record } label: {
                        Label("自己填", systemImage: "pencil")
                    }
                    .tint(Color(red: 0x63 / 255, green: 0x63 / 255, blue: 0x66 / 255))
                    .accessibilityIdentifier("rawEntrySwipeManualFill")
                }
            }
        }
    }

    @ViewBuilder
    func statusBadge(_ record: RawEntryHistoryRecord) -> some View {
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

    func problemText(_ record: RawEntryHistoryRecord) -> String? {
        guard record.status == .failed || record.errorMessage != nil, record.filter == .untranscribed else { return nil }
        // A run stopped by closing the app is unfinished, not a failure.
        let title = record.errorMessage == WorkflowRecovery.interruptedMessage
            ? String(localized: "转录未完成") : String(localized: "转录失败")
        guard let reason = AppText.display(record.errorMessage) else { return title }
        return String(localized: "\(title)：\(reason)")
    }

    func accessibilityText(_ record: RawEntryHistoryRecord) -> String {
        var parts = [record.originalText, RawEntryHistoryPresentation.friendlyTimeText(record.createdAt), record.displayStatus]
        if let error = AppText.display(record.errorMessage) { parts.append(error) }
        return parts.joined(separator: AppText.comma)
    }

    /// 待批准 switches to group selection only when it holds reviewable groups;
    /// older pending records without a group keep plain select/delete.
    var usesGroupSelection: Bool { currentFilter == .pending && !review.groups.isEmpty }

    func tap(_ record: RawEntryHistoryRecord) {
        if selection.isSelecting {
            guard !deleter.isDeleting, !isTranscribing else { return }
            if selection.selectedIDs.contains(record.id) { selection.selectedIDs.remove(record.id) }
            else { selection.selectedIDs.insert(record.id) }
        } else if record.candidateGroupID != nil, record.filter == .approved {
            candidateSource = record
        } else if record.filter == .untranscribed {
            recordSheet = record
        }
    }
}
