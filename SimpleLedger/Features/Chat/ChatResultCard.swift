import SwiftData
import SwiftUI

/// 「一共 4 笔，对吗？」：所有等同意的结果在一张卡片里。点一笔就能改。
struct ChatResultCard: View {
    let chat: ChatController
    /// Its place in the chat (`ChatTimeline.Item.id`).
    let id: String
    @Environment(\.modelContext) private var modelContext
    /// The record that was just changed, lit up for a moment.
    @State private var lit: UUID?
    /// The title stays while the empty card fades out.
    @State private var lastCount = 0

    private var container: ModelContainer { modelContext.container }
    private var review: PendingReviewController { chat.review }

    var body: some View {
        ChatReveal(id, chat.reveals) { content }
            .padding(EdgeInsets(top: 18, leading: Self.margin, bottom: 16, trailing: Self.margin))
            .background(ChatStyle.card, in: shape)
            .overlay { shape.strokeBorder(ChatStyle.line, lineWidth: 0.5) }
            // Nothing of it is there before its turn.
            .opacity(chat.reveals.phase(id) == .waiting ? 0 : 1)
            .animation(.easeOut(duration: ChatMotion.lineFade), value: chat.reveals.phase(id) == .waiting)
            .disabled(chat.isTranscribing)
            .onChange(of: chat.candidateCount, initial: true) { _, count in if count > 0 { lastCount = count } }
            .onChange(of: chat.changed.count) { light(chat.changed.id) }
    }

    private static let margin: CGFloat = 18

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).chatFont(18, .semibold)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("chatCardTitle")
                .chatRevealLines()
                .padding(.bottom, 12)
            ForEach(review.groups) { group in
                ForEach(group.snapshot.candidates) { candidate in
                    VStack(spacing: 0) {
                        ChatLine()
                        row(candidate, in: group)
                    }
                    .chatRevealBlock()
                }
                if hasNotes(group) {
                    VStack(alignment: .leading, spacing: 0) { groupNotes(group) }.chatRevealBlock()
                }
            }
            if chat.candidateCount > 0 {
                VStack(spacing: 14) {
                    ChatLine()
                    agree
                }
                .chatRevealBlock()
            }
        }
    }

    private func light(_ id: UUID?) {
        withAnimation(ChatMotion.highlightIn) { lit = id }
        Task {
            try? await Task.sleep(for: .seconds(ChatMotion.highlightStays))
            withAnimation(ChatMotion.highlightOut) { if lit == id { lit = nil } }
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 28, style: .continuous) }

    private var title: LocalizedStringKey {
        let count = review.groups.isEmpty ? lastCount : chat.candidateCount
        return count == 0 ? "没认出账目" : "一共 \(count) 笔，对吗？"
    }

    // MARK: Rows

    private func row(_ candidate: ParsedTransactionCandidate, in group: PendingReviewGroup) -> some View {
        let missing = missingText(candidate, in: group)
        return Button { chat.open(candidate, in: group) } label: {
            ChatRecordLayout {
                VStack(alignment: .leading, spacing: 3) {
                    ChatRecordText(title: candidate.transactionDescription.isEmpty ? String(localized: "内容待补充") : candidate.transactionDescription,
                                   details: [details(candidate)], changes: changes(candidate), titleSize: 17)
                    if let missing {
                        Text(verbatim: missing).chatFont(13).foregroundStyle(ChatStyle.warning)
                            .multilineTextAlignment(.leading)
                            .accessibilityIdentifier("chatMissing")
                    }
                }
                amount(candidate)
            }
            .frame(minHeight: 60)
            .padding(.vertical, 6)
            .padding(.horizontal, Self.margin)
            // In the margin, so it takes no width from the name and the amount.
            .overlay(alignment: .trailing) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ChatStyle.note.opacity(0.7))
                    .padding(.trailing, 6)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(ChatRowButtonStyle(isLit: lit == candidate.id))
        // From edge to edge of the card.
        .padding(.horizontal, -Self.margin)
        .accessibilityHint("轻点修改")
        .accessibilityIdentifier("chatCandidate")
    }

    @ViewBuilder
    private func amount(_ candidate: ParsedTransactionCandidate) -> some View {
        if candidate.type == .nonPersonalPayment, candidate.actualAmountCents == 0 {
            // 代付: nothing of it is the user's own; the account change is written below.
            let code = candidate.currency ?? CurrencyTable.legacyCode
            ChatAmount(currency: code, number: Money.unsignedGrouped(0, currency: code), size: 22, rolls: true)
        } else if let shown = CandidatePresentation.rowAmount(candidate) {
            let parts = shown.text.split(separator: " ", maxSplits: 1).map(String.init)
            let sign = parts[0].hasPrefix("+") ? "+" : ""
            ChatAmount(currency: String(parts[0].dropFirst(sign.count)), number: sign + (parts.last ?? ""), size: 22,
                       isIncome: shown.cents > 0, rolls: true)
        } else {
            ChatAmount(currency: candidate.currency ?? CurrencyTable.legacyCode, number: "?", size: 22, rolls: true)
        }
    }

    /// "12月27日，正餐，DBS"
    private func details(_ candidate: ParsedTransactionCandidate) -> String {
        let date = candidate.transactionDate.map { CandidatePresentation.dayText($0) } ?? String(localized: "日期待补充")
        // The accounts of a 兑换／转账 are in the line below.
        let parts = candidate.type == .internalTransfer ? [String(localized: "兑换 / 转账")]
            : CandidatePresentation.subtitleParts(candidate, names: review.accountNames)
        return ([date] + parts).joined(separator: AppText.comma)
    }

    /// Only when they differ from the personal amount (代付、转账、外币).
    private func changes(_ candidate: ParsedTransactionCandidate) -> [String] {
        guard CandidatePresentation.movementsDiffer(candidate) || candidate.hasCrossCurrencyMovement else { return [] }
        return ChatMovementText.lines(ChatMovementText.changes(of: candidate, names: review.accountNames),
                                      type: candidate.type, actual: candidate.actualAmountCents)
    }

    private func missingText(_ candidate: ParsedTransactionCandidate, in group: PendingReviewGroup) -> String? {
        let titles = review.fixItems(for: group).compactMap { item -> String? in
            switch item {
            case .amount(let id, _), .account(let id), .doubts(let id, _), .other(let id, _):
                id == candidate.id ? item.title : nil
            case .groupDoubts: nil
            }
        }
        return titles.isEmpty ? nil : titles.joined(separator: AppText.period)
    }

    private func hasNotes(_ group: PendingReviewGroup) -> Bool {
        group.candidateCount == 0 || !group.snapshot.ambiguities.isEmpty
            || review.failures[group.sourceID] != nil || balanceReason(group) != nil
    }

    /// What concerns the whole sentence: a doubt, no record in it, or the
    /// reason it was not posted.
    @ViewBuilder
    private func groupNotes(_ group: PendingReviewGroup) -> some View {
        let quote = PendingReviewController.excerpt(group.snapshot.source.originalText)
        if group.candidateCount == 0 {
            ChatLine()
            VStack(alignment: .leading, spacing: 10) {
                Text("“\(quote)”里没有认出账目。").chatFont(15)
                ChatFlow {
                    ChatChip(title: String(localized: "添加一笔")) { chat.add(to: group) }
                        .accessibilityIdentifier("chatAddRecord")
                    ChatChip(title: String(localized: "无需入账")) { chat.closeWithoutPosting(group, in: container) }
                        .accessibilityIdentifier("chatNoPosting")
                }
            }
            .padding(.vertical, 12)
        }
        if !group.snapshot.ambiguities.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: "“\(quote)”\(group.snapshot.ambiguities.map { AppText.display($0) }.joined(separator: " "))")
                    .chatFont(13).foregroundStyle(ChatStyle.warning)
                ChatChip(title: String(localized: "没问题")) { chat.acknowledge(group, in: container) }
                    .accessibilityIdentifier("chatAcknowledge")
            }
            .padding(.bottom, 12)
        }
        if let reason = review.failures[group.sourceID] ?? balanceReason(group) {
            Text("没记进去：\(reason)").chatFont(13).foregroundStyle(ChatStyle.danger)
                .padding(.bottom, 12)
                .accessibilityIdentifier("chatFailureReason")
        }
    }

    /// A block that no row explains already (e.g. the balance would go below 0).
    private func balanceReason(_ group: PendingReviewGroup) -> String? {
        guard group.candidateCount > 0, review.fixItems(for: group).isEmpty else { return nil }
        return group.blockReason
    }

    // MARK: 同意

    private var agree: some View {
        Button {
            withAnimation(ChatMotion.confirm) { chat.agree(in: container) }
        } label: {
            Text("同意").chatFont(17, .semibold)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(ChatStyle.action, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(chat.agreeable.isEmpty)
        .opacity(chat.agreeable.isEmpty ? 0.4 : 1)
        .accessibilityIdentifier("chatAgree")
    }
}

/// A row of the card: grey while pressed, blue for a moment after a change.
private struct ChatRowButtonStyle: ButtonStyle {
    let isLit: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background {
            ZStack {
                ChatStyle.action.opacity(isLit ? 0.16 : 0)
                ChatStyle.text.opacity(configuration.isPressed ? 0.08 : 0)
            }
        }
    }
}

struct ChatLine: View {
    var body: some View { Rectangle().fill(ChatStyle.line).frame(height: 0.5).accessibilityHidden(true) }
}
