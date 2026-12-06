import SwiftData
import SwiftUI

extension RawEntryHistoryView {
    // MARK: 待批准 card

    @ViewBuilder
    func pendingCard(_ group: PendingReviewGroup) -> some View {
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
                        .accessibilityValue(String(localized: "创建于 \(RawEntryHistoryPresentation.timestampText(snapshot.source.createdAt))"))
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
                    fixBox(item, prefix: index == 0 ? String(localized: "待补充 \(missing) 项：") : nil, group: group)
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
                Text(verbatim: String(localized: "AI 理解：\(summary)"))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("candidateAISummary")
            }
        }
    }

    func confirmTitle(_ snapshot: PendingCandidateSnapshot) -> String {
        switch snapshot.candidates.count {
        case 0: String(localized: "无需入账")
        case 1: String(localized: "确认")
        default: String(localized: "确认 \(snapshot.candidates.count) 笔")
        }
    }

    func candidateRow(_ candidate: ParsedTransactionCandidate, index: Int,
                              group: PendingReviewGroup) -> some View {
        let shown = CandidatePresentation.rowAmount(candidate)
        let missingAmount = shown == nil
        return Button { review.edit(candidate, in: group) } label: {
            // 3.0: "SGD 5.80" is wider than the old bare figure; at accessibility
            // sizes it goes on its own line so the description is not squeezed.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: candidate.transactionDescription.isEmpty ? String(localized: "未填写内容") : candidate.transactionDescription)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(CandidatePresentation.subtitle(candidate, names: review.accountNames))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Text(shown?.text ?? "\(candidate.currency ?? CurrencyTable.legacyCode) ?")
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(missingAmount ? .orange : AmountStyle.color(shown?.cents))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("candidateEdit\(index)")
    }

    // MARK: 账户变化 (collapsed by default; opens itself when it differs)

    func movementsExpanded(_ group: PendingReviewGroup) -> Bool {
        let hasMovements = group.snapshot.candidates.contains { !$0.movements.isEmpty }
        guard hasMovements else { return false }
        return movementToggles[group.id] ?? group.snapshot.candidates.contains { CandidatePresentation.movementsDiffer($0) }
    }

    func movementToggle(_ group: PendingReviewGroup) -> some View {
        let expanded = movementsExpanded(group)
        let candidates = group.snapshot.candidates
        let summary = candidates.count == 1 && !expanded
            ? CandidatePresentation.movementLines(candidates[0], names: review.accountNames).joined(separator: AppText.comma)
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

    func movementBox(_ group: PendingReviewGroup) -> some View {
        let differs = group.snapshot.candidates.contains { CandidatePresentation.movementsDiffer($0) }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(group.snapshot.candidates.enumerated()), id: \.element.id) { index, candidate in
                ForEach(Array(candidate.movements.enumerated()), id: \.offset) { position, movement in
                    Button { review.edit(candidate, in: group) } label: {
                        HStack {
                            Text(movement.accountID.map { review.accountNames[$0] ?? String(localized: "账户不可用") } ?? String(localized: "账户待选择"))
                            Spacer()
                            Text(movement.deltaCents.map {
                                AmountStyle.compact($0, currency: CandidatePresentation.currency(of: candidate,
                                                                                                movement: position))
                            } ?? String(localized: "金额待补充"))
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
    func fixBox(_ item: PendingFixItem, prefix: String?, group: PendingReviewGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text((prefix ?? "") + item.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            switch item {
            case .amount(let candidateID, _):
                HStack(spacing: 10) {
                    AmountTextField("0.00", text: Binding(
                        get: { amountInputs[candidateID] ?? "" },
                        set: { amountInputs[candidateID] = $0 }))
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
                        ForEach(review.accountChoices(for: candidateID, in: group), id: \.self) { id in
                            accountChip(review.accountNames[id] ?? String(localized: "账户"), id: id, candidateID: candidateID, group: group)
                        }
                        accountChip(String(localized: "未指定"), id: nil, candidateID: candidateID, group: group)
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

    func accountChip(_ name: String, id: UUID?, candidateID: UUID, group: PendingReviewGroup) -> some View {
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

    func pendingSelectCard(_ group: PendingReviewGroup) -> some View {
        let snapshot = group.snapshot
        let selected = selection.selectedIDs.contains(group.sourceID)
        let meta = [String(localized: "\(snapshot.candidates.count) 笔"),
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
                        Text(CandidatePresentation.cardAmount(
                            total, currency: CandidatePresentation.groupCurrency(snapshot) ?? CurrencyTable.legacyCode))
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
        .accessibilityLabel(CandidatePresentation.groupTitle(snapshot) + AppText.comma
                            + (group.blockReason.map { String(localized: "\($0)，不能批量确认") } ?? meta))
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("pendingGroupCard")
    }
}
