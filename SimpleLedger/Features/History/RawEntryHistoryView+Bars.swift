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
                        style: .records,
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
            if !showsApprovedOnly, let toast = otherAI.toast {
                OtherAIToastView(toast: toast) { otherAI.toast = nil }
            }
            if selection.isSelecting {
                if usesGroupSelection { pendingSelectionBar } else { deleteAndTranscribeBar }
            } else if currentFilter == .untranscribed, !transcribableIDs.isEmpty, !isTranscribing {
                otherAIBar(transcribableIDs) {
                    EmptyView()
                } primary: {
                    Button { startTranscription(transcribableIDs) } label: {
                        Label("全部转录（\(transcribableIDs.count)）", systemImage: "sparkles").primaryLabelFrame()
                    }
                    .primaryActionStyle()
                    .accessibilityIdentifier("rawEntryTranscribeAll")
                }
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

    /// 3.1「其他 AI」(design 01a/01b, revision 2026-12-12) next to the main
    /// action. The first layout that fits is used: one row with room for
    /// "已复制提示词"; one row where that text shrinks into the "其他 AI" width;
    /// at very long texts or large type, 其他 AI on its own row. The 3-second
    /// copied state never changes the layout.
    func otherAIBar<Leading: View, Primary: View>(
        _ ids: Set<UUID>, disabled: Bool = false, @ViewBuilder leading: () -> Leading, @ViewBuilder primary: () -> Primary
    ) -> some View {
        let leading = leading(), primary = primary()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { leading; otherAIButton(ids, reservesCopiedWidth: true).disabled(disabled); primary }
            HStack(spacing: 10) { leading; otherAIButton(ids, reservesCopiedWidth: false).disabled(disabled); primary }
            VStack(spacing: 10) {
                otherAIButton(ids, reservesCopiedWidth: false, fillsWidth: true).disabled(disabled)
                HStack(spacing: 10) { leading; primary }
            }
        }
    }

    /// One tap copies the prompt for these notes; the button reads
    /// "已复制提示词" for 3 seconds. Blue icon, primary-colour text (design).
    func otherAIButton(_ ids: Set<UUID>, reservesCopiedWidth: Bool, fillsWidth: Bool = false) -> some View {
        let copied = promptCopied != nil
        let idle = Label {
            Text("其他 AI").foregroundStyle(.primary)
        } icon: {
            Image(systemName: "arrow.up.forward.app").foregroundStyle(Color.accentColor)
        }
        let done = Label {
            Text("已复制提示词").foregroundStyle(.primary)
        } icon: {
            Image(systemName: "checkmark").foregroundStyle(.green)
        }
        return Button {
            guard otherAI.copyPrompt(noteIDs: ids, in: modelContext.container) else { return }
            promptCopied = UUID()
        } label: {
            Group {
                if reservesCopiedWidth {
                    ZStack {
                        idle.opacity(copied ? 0 : 1)
                        done.opacity(copied ? 1 : 0)
                    }
                } else {
                    idle.opacity(copied ? 0 : 1)
                        .overlay { done.minimumScaleFactor(0.5).opacity(copied ? 1 : 0) }
                }
            }
            .font(.headline)
            .lineLimit(1)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 34)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .fixedSize(horizontal: !fillsWidth, vertical: false)
        .accessibilityLabel(copied ? String(localized: "已复制提示词") : String(localized: "其他 AI"))
        .accessibilityHint(String(localized: "把提示词和这些原文复制到剪贴板，交给你自己的 AI"))
        .accessibilityIdentifier("rawEntryOtherAI")
        .sensoryFeedback(.success, trigger: promptCopied)
        .task(id: promptCopied) {
            guard promptCopied != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            promptCopied = nil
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
        let trash = Button(role: .destructive, action: prepareDeletion) {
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

        return Group {
            if currentFilter == .untranscribed {
                otherAIBar(selectedTranscriptionIDs, disabled: selectedTranscriptionIDs.isEmpty || isTranscribing) {
                    trash
                } primary: {
                    Button { startTranscription(selectedTranscriptionIDs) } label: {
                        Label("AI 转录 \(selectedTranscriptionIDs.count) 条", systemImage: "sparkles")
                            .primaryLabelFrame()
                    }
                    .primaryActionStyle()
                    .disabled(selectedTranscriptionIDs.isEmpty || isTranscribing)
                    .accessibilityIdentifier("rawEntryTranscribeSelected")
                }
            } else {
                HStack(spacing: 12) {
                    trash
                    Spacer()
                }
            }
        }
    }
}
