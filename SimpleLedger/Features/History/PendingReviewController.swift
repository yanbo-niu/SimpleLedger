import Foundation
import Observation
import SwiftData

/// One pending group shown as a card in 待批准. `blockReason` comes from a
/// read-only `prepareApproval` dry run, i.e. the exact final checks the
/// approval itself repeats; nothing here is a second validation rule.
struct PendingReviewGroup: Identifiable {
    let sourceID: UUID
    let snapshot: PendingCandidateSnapshot
    let aiSummary: String?
    let blockReason: String?
    /// Current reminders per candidate, recomputed by `CandidateReviewValidation`.
    let issues: [UUID: [String]]

    var id: UUID { sourceID }
    var isApprovable: Bool { blockReason == nil }
    var candidateCount: Int { snapshot.candidates.count }
}

/// Something still missing on a card, with the inline control that fixes it.
enum PendingFixItem: Identifiable {
    case amount(candidateID: UUID, prompt: String)
    case account(candidateID: UUID)
    case doubts(candidateID: UUID, texts: [String])
    case other(candidateID: UUID, fields: [String])
    case groupDoubts(texts: [String])

    var id: String {
        switch self {
        case .amount(let id, _): "amount-\(id)"
        case .account(let id): "account-\(id)"
        case .doubts(let id, _): "doubts-\(id)"
        case .other(let id, _): "other-\(id)"
        case .groupDoubts: "group"
        }
    }

    /// How many things this box asks for ("还差 N 项").
    var count: Int {
        switch self {
        case .other(_, let fields): fields.count
        default: 1
        }
    }

    var title: String {
        switch self {
        case .amount(_, let prompt): prompt
        case .account: String(localized: "请选择付款账户")
        case .doubts(_, let texts): texts.map { AppText.display($0) }.joined(separator: " ")
        case .other(_, let fields): fields.joined(separator: AppText.listComma)
        case .groupDoubts(let texts): texts.map { AppText.display($0) }.joined(separator: " ")
        }
    }
}

/// The approvals just made, kept a few seconds for "撤销".
struct UndoableApproval: Identifiable {
    struct Entry {
        let groupID: UUID
        let approvalID: UUID
        let summary: String?
    }
    let id = UUID()
    let entries: [Entry]
    let transactionCount: Int
}

/// State and actions for card review. Every write goes through
/// `CandidateReviewStore`; this type never creates transactions, candidates or
/// receipts itself. 2.3: a tap on "确认" is the explicit approval (the user
/// agreed to drop the extra dialog); it still runs prepare → approve.
@MainActor
@Observable
final class PendingReviewController {
    private(set) var groups: [PendingReviewGroup] = []
    private(set) var accountNames: [UUID: String] = [:]
    /// SGD rows for pre-3.0 candidates.
    private(set) var legacyAccountOrder: [UUID] = []
    private(set) var accountOrder: [UUID] = []
    private var chargeable: Set<UUID> = []
    var editingSession: CandidateEditingSession?
    var pendingDiscard: [PendingReviewGroup] = []
    var showsDiscard = false
    var errorMessage: String?
    var resultMessage: String?
    private(set) var lastApproval: UndoableApproval?
    /// Why the last confirm left an original unposted, by source ID (the chat
    /// shows each reason next to its records).
    private(set) var failures: [UUID: String] = [:]
    private let store: CandidateReviewStore

    init(store: CandidateReviewStore? = nil) {
        self.store = store ?? CandidateReviewStore()
    }

    func group(for sourceID: UUID) -> PendingReviewGroup? { groups.first { $0.sourceID == sourceID } }

    /// 3.0 candidates choose any account; pre-3.0 candidates SGD rows only.
    func accountChoices(for candidate: ParsedTransactionCandidate) -> [UUID] {
        // 3.15: an outside currency is never held, so cash cannot pay it.
        candidate.currency == nil ? legacyAccountOrder
            : OutsideCurrencyTable.contains(candidate.currency) ? accountOrder.filter(chargeable.contains) : accountOrder
    }

    func accountChoices(for candidateID: UUID, in group: PendingReviewGroup) -> [UUID] {
        group.snapshot.candidates.first { $0.id == candidateID }.map(accountChoices(for:)) ?? []
    }

    /// Re-reads committed groups for the visible pending originals.
    func load(sourceIDs: [UUID], in container: ModelContainer) {
        // Pre-3.0 candidates use SGD rows; 3.0 candidates pick an account.
        let accounts = ((try? AccountStore.load(in: container)) ?? []).filter { $0.currency == CurrencyTable.legacyCode }
        accountNames = (try? AccountStore.names(in: container)) ?? [:]
        legacyAccountOrder = accounts.map(\.id)
        let accountGroups = (try? AccountStore.groups(in: container)) ?? []
        accountOrder = accountGroups.map(\.id)
        chargeable = Set(accountGroups.filter { AccountLineResolver.chargeLine(of: $0) != nil }.map(\.id))
        let accountIDs = Set(legacyAccountOrder).union(accountOrder)
        groups = sourceIDs.compactMap { sourceID in
            guard let snapshot = try? PendingCandidateReader.load(sourceID: sourceID, in: container),
                  !snapshot.isCompleted else { return nil }
            var reason: String?
            do {
                _ = try store.prepareApproval(groupID: snapshot.id, expectedRevision: snapshot.revision, in: container)
            } catch {
                reason = Self.blockText(error, snapshot: snapshot)
            }
            var issues: [UUID: [String]] = [:]
            for candidate in snapshot.candidates {
                if let checked = try? CandidateReviewValidation.validate(candidate, source: snapshot.source,
                                                                         accountIDs: accountIDs) {
                    issues[candidate.id] = checked.ambiguities
                } else {
                    issues[candidate.id] = [Self.inconsistentText]
                }
            }
            return PendingReviewGroup(sourceID: sourceID, snapshot: snapshot,
                                      aiSummary: store.summary(for: snapshot), blockReason: reason, issues: issues)
        }
    }

    // MARK: Confirm (button, swipe, batch) and undo

    /// One tap = explicit approval of exactly the group revision on screen.
    @discardableResult
    func confirm(_ group: PendingReviewGroup, in container: ModelContainer) -> Bool {
        confirm([group], in: container) == 1
    }

    /// Each group is its own atomic, idempotent approval. A failure leaves that
    /// group pending and never affects groups already approved.
    @discardableResult
    func confirm(_ selected: [PendingReviewGroup], in container: ModelContainer) -> Int {
        cancelConfirmations()
        resultMessage = nil
        var entries: [UndoableApproval.Entry] = []
        var posted = 0
        var failures: [String] = []
        self.failures = [:]
        for group in selected {
            do {
                let request = try store.prepareApproval(groupID: group.snapshot.id,
                                                        expectedRevision: group.snapshot.revision, in: container)
                let result = try store.approve(request, in: container)
                // An empty group ("无需入账") posts nothing, so there is nothing to undo.
                if !result.wasAlreadyCompleted && !result.transactionIDs.isEmpty {
                    entries.append(.init(groupID: group.snapshot.id, approvalID: request.id, summary: group.aiSummary))
                }
                posted += result.transactionIDs.count
            } catch CandidateReviewError.alreadyCompleted where group.snapshot.linkedOriginalID != nil {
                // 3.15: a reply, completed with its original just now.
            } catch {
                failures.append("「\(Self.excerpt(group.snapshot.source.originalText))」：\(error.localizedDescription)")
                self.failures[group.sourceID] = error.localizedDescription
            }
        }
        lastApproval = entries.isEmpty ? nil : UndoableApproval(entries: entries, transactionCount: posted)
        if !failures.isEmpty {
            let done = selected.count - failures.count
            let list = failures.joined(separator: "\n")
            resultMessage = done > 0
                ? String(localized: "已入账 \(done) 条；\(failures.count) 条未入账，仍保留为待确认：\n\(list)")
                : String(localized: "\(failures.count) 条未入账，仍保留为待确认：\n\(list)")
        }
        return selected.count - failures.count
    }

    /// Reverts the approvals of the last confirm, each atomically.
    func undoLastApproval(in container: ModelContainer) {
        guard let approval = lastApproval else { return }
        lastApproval = nil
        var failed = 0
        for entry in approval.entries {
            do {
                try store.undoApproval(groupID: entry.groupID, approvalID: entry.approvalID,
                                       restoringSummary: entry.summary, in: container)
            } catch {
                failed += 1
            }
        }
        if failed > 0 {
            errorMessage = failed == approval.entries.count
                ? CandidateReviewError.undoUnavailable.localizedDescription
                : String(localized: "有 \(failed) 条未能撤销，已保留在账本中。\(CandidateReviewError.undoUnavailable.localizedDescription)")
        }
    }

    func expireUndo(_ id: UUID) {
        if lastApproval?.id == id { lastApproval = nil }
    }

    // MARK: Inline fixes (immediately persisted with revision checks)

    /// Fills the SGD amount the card asks for. Expense vs income comes from the
    /// candidate's own type; an RMB purchase is an expense by definition.
    func fillAmount(_ text: String, candidateID: UUID, in group: PendingReviewGroup, container: ModelContainer) {
        guard let candidate = group.snapshot.candidates.first(where: { $0.id == candidateID }) else { return }
        do {
            let magnitude = try Money.parse(text, currency: candidate.currency ?? CurrencyTable.legacyCode)
            guard magnitude > 0 else { throw ManualTransactionError.invalidAmount }
            var draft = CandidateEditDraft(candidate: candidate)
            if draft.type == nil && draft.paymentMethod == .rmb { draft.type = .personalExpense }
            let signed = draft.type == .personalIncome ? magnitude : -magnitude
            let code = candidate.currency ?? CurrencyTable.legacyCode
            draft.actualAmountText = Money.formatted(signed, currency: code)
            // 3.5: an account in another currency keeps its own amount (实际扣款).
            if draft.movementDrafts.count == 1, !draft.hasCrossCurrencyMovement, draft.type == .personalExpense || draft.type == .personalIncome {
                draft.movementDrafts[0].amountText = Money.formatted(signed, currency: code)
            }
            try save(draft, group: group, in: container)
        } catch {
            errorMessage = String(localized: "请输入大于 0 的 \(candidate.currency ?? CurrencyTable.legacyCode) 金额，最多两位小数。")
        }
    }

    /// Picks the paying account (or 未指定) for an ordinary personal candidate;
    /// the account change defaults to the same amount, like manual entry.
    func chooseAccount(_ accountID: UUID?, candidateID: UUID, in group: PendingReviewGroup, container: ModelContainer,
                       settling doubts: Set<String> = [], asksCurrency: Bool = false) {
        guard let candidate = group.snapshot.candidates.first(where: { $0.id == candidateID }) else { return }
        var draft = CandidateEditDraft(candidate: candidate)
        draft.settledDoubts = doubts
        if let accountID {
            draft.paymentMethod = .sgdAccount
            draft.movementDrafts = [ManualMovementDraft(accountID: accountID)]
            // 3.5: as in the editor, an account without the record's currency
            // changes in its own currency and waits for the amount (待补充).
            let groups = (try? AccountStore.groups(in: container)) ?? []
            draft.syncAccountCurrency(groups: groups)
            if asksCurrency, ChatQuestions.isCurrencyMissing(candidate, in: group, account: groups.first { $0.id == accountID }) {
                draft.newDoubts = [CandidateIssueText.currencyMissing]
            }
            if !draft.hasCrossCurrencyMovement { draft.movementDrafts[0].amountText = draft.actualAmountText }
        } else {
            draft.paymentMethod = nil
            draft.movementDrafts = []
        }
        do { try save(draft, group: group, in: container) }
        catch { errorMessage = error.localizedDescription }
    }

    /// "没问题": the user has checked the AI's stated doubts on this candidate.
    func acknowledge(candidateID: UUID, in group: PendingReviewGroup, container: ModelContainer) {
        guard let candidate = group.snapshot.candidates.first(where: { $0.id == candidateID }) else { return }
        var draft = CandidateEditDraft(candidate: candidate)
        draft.resolvesAmbiguities = true
        do { try save(draft, group: group, in: container) }
        catch { errorMessage = error.localizedDescription }
    }

    func acknowledgeGroup(_ group: PendingReviewGroup, in container: ModelContainer) {
        do {
            try store.resolveGroupAmbiguities(groupID: group.snapshot.id, expectedRevision: group.snapshot.revision,
                                              in: container)
        } catch { errorMessage = error.localizedDescription }
    }

    /// One field changed in the chat card; everything else stays as it is.
    func change(candidateID: UUID, in group: PendingReviewGroup, container: ModelContainer,
                _ edit: (inout CandidateEditDraft) -> Void) {
        guard let candidate = group.snapshot.candidates.first(where: { $0.id == candidateID }) else { return }
        var draft = CandidateEditDraft(candidate: candidate)
        edit(&draft)
        do { try save(draft, group: group, in: container) }
        catch { errorMessage = error.localizedDescription }
    }

    func remove(candidateID: UUID, in group: PendingReviewGroup, container: ModelContainer) {
        failures[group.sourceID] = nil
        do {
            try store.removeCandidate(groupID: group.snapshot.id, expectedRevision: group.snapshot.revision,
                                      candidateID: candidateID, in: container)
        } catch { errorMessage = error.localizedDescription }
    }

    /// 不记这笔 (Beta 版): see `CandidateReviewStore.skipCandidate`.
    func skip(candidateID: UUID, in group: PendingReviewGroup, container: ModelContainer) throws -> Bool {
        let isUntranscribed = try store.skipCandidate(groupID: group.snapshot.id, expectedRevision: group.snapshot.revision,
                                                      candidateID: candidateID, in: container)
        failures[group.sourceID] = nil
        return isUntranscribed
    }

    private func save(_ draft: CandidateEditDraft, group: PendingReviewGroup, in container: ModelContainer) throws {
        cancelConfirmations()
        failures[group.sourceID] = nil
        try store.saveCandidate(groupID: group.snapshot.id, expectedRevision: group.snapshot.revision,
                                draft: draft, in: container)
    }

    /// What is still missing on a card, in display order.
    func fixItems(for group: PendingReviewGroup) -> [PendingFixItem] {
        var items: [PendingFixItem] = []
        if !group.snapshot.ambiguities.isEmpty { items.append(.groupDoubts(texts: group.snapshot.ambiguities)) }
        for candidate in group.snapshot.candidates {
            let issues = group.issues[candidate.id] ?? []
            guard !issues.isEmpty else { continue }
            let personal = candidate.type == .personalExpense || candidate.type == .personalIncome
            var covered: Set<String> = []
            let amountTexts: Set<String> = [String(localized: "请补充明确的实际个人收支 SGD 金额。"), String(localized: "请确认金额和币种；人民币消费须提供 SGD 等值。"),
                                            CandidateIssueText.needsAmount]
            if issues.contains(where: amountTexts.contains),
               personal || candidate.paymentMethod == .rmb {
                let code = candidate.currency ?? CurrencyTable.legacyCode
                items.append(.amount(candidateID: candidate.id,
                                     prompt: candidate.paymentMethod == .rmb ? String(localized: "请输入折合金额（SGD）") : String(localized: "请输入金额（\(code)）")))
                covered.formUnion(amountTexts)
            }
            let accountTexts: Set<String> = [String(localized: "请确认 SGD 账户及其变化建议。"), String(localized: "请确认账户变化对应的真实 SGD 账户。"),
                                             String(localized: "请补充 SGD 账户变化金额。"), CandidateIssueText.needsAccountChoice,
                                             CandidateIssueText.needsAccount, CandidateIssueText.needsAccountAmount,
                                             CandidateIssueText.needsChargedAccount]
            if personal, candidate.paymentMethod != .rmb, candidate.movements.count <= 1,
               issues.contains(where: accountTexts.contains), !accountChoices(for: candidate).isEmpty {
                items.append(.account(candidateID: candidate.id))
                covered.formUnion(accountTexts)
            }
            let doubts = issues.filter { !CandidateIssueText.isFieldCheck($0) }
            if !doubts.isEmpty { items.append(.doubts(candidateID: candidate.id, texts: doubts)) }
            var fields: [String] = []
            for text in issues where CandidateIssueText.isFieldCheck(text) && !covered.contains(text) {
                let name = CandidateIssueText.fieldName(text)
                if !fields.contains(name) { fields.append(name) }
            }
            if !fields.isEmpty { items.append(.other(candidateID: candidate.id, fields: fields)) }
        }
        return items
    }

    // MARK: Editing

    func edit(_ candidate: ParsedTransactionCandidate, in group: PendingReviewGroup) {
        cancelConfirmations()
        editingSession = CandidateEditingSession(groupID: group.snapshot.id, revision: group.snapshot.revision,
                                                 source: group.snapshot.source,
                                                 draft: CandidateEditDraft(candidate: candidate), isNew: false)
    }

    func edit(candidateID: UUID, in group: PendingReviewGroup) {
        guard let candidate = group.snapshot.candidates.first(where: { $0.id == candidateID }) else { return }
        edit(candidate, in: group)
    }

    /// Swipe "编辑": the first candidate that still needs something, else the first.
    func editFirst(in group: PendingReviewGroup) {
        let candidates = group.snapshot.candidates
        if let candidate = candidates.first(where: { !(group.issues[$0.id] ?? []).isEmpty }) ?? candidates.first {
            edit(candidate, in: group)
        } else {
            add(to: group)
        }
    }

    func add(to group: PendingReviewGroup) {
        cancelConfirmations()
        editingSession = CandidateEditingSession(groupID: group.snapshot.id, revision: group.snapshot.revision,
                                                 source: group.snapshot.source,
                                                 draft: CandidateEditDraft(source: group.snapshot.source), isNew: true)
    }

    // MARK: Delete = "无需入账" (confirmed)

    func prepareDiscard(_ selected: [PendingReviewGroup]) {
        cancelConfirmations()
        guard !selected.isEmpty else { return }
        pendingDiscard = selected
        showsDiscard = true
    }

    func discard(in container: ModelContainer) {
        let selected = pendingDiscard
        pendingDiscard = []
        showsDiscard = false
        var failures = 0
        for group in selected {
            do {
                try store.completeWithoutPosting(groupID: group.snapshot.id, expectedRevision: group.snapshot.revision,
                                                 in: container)
            } catch { failures += 1 }
        }
        if failures > 0 {
            errorMessage = String(localized: "有 \(failures) 条记录已发生变化，未予处理。请刷新后重试。")
        }
    }

    func cancelConfirmations() {
        showsDiscard = false
        pendingDiscard = []
    }

    // MARK: Presentation text

    static var inconsistentText: String { String(localized: "内容前后不一致，请轻点修改。") }

    private static func blockText(_ error: Error, snapshot: PendingCandidateSnapshot) -> String {
        if (error as? CandidateReviewError) == .unresolved || (error as? CandidateReviewError) == .invalidCandidate {
            if snapshot.candidates.count > 1,
               let index = snapshot.candidates.firstIndex(where: CandidatePresentation.needsSupplement) {
                return String(localized: "第\(CandidatePresentation.ordinal(index + 1))笔待补充信息")
            }
            return snapshot.ambiguities.isEmpty ? String(localized: "有信息待补充") : String(localized: "有疑问待核对")
        }
        return error.localizedDescription
    }

    static func excerpt(_ text: String) -> String {
        text.count > 16 ? String(text.prefix(16)) + "…" : text
    }
}

/// Read-only text for candidate cards.
enum CandidatePresentation {
    /// "第一笔" in Chinese; other languages use the plain number.
    static func ordinal(_ number: Int) -> String {
        guard Bundle.main.preferredLocalizations.first?.hasPrefix("zh") ?? true else { return "\(number)" }
        let digits = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        return number <= 10 ? digits[number] : "\(number)"
    }

    static func needsSupplement(_ candidate: ParsedTransactionCandidate) -> Bool {
        !candidate.ambiguities.isEmpty || candidate.actualAmountCents == nil || candidate.transactionDate == nil
            || candidate.type == nil || candidate.movements.contains { $0.accountID == nil || $0.deltaCents == nil }
    }

    /// "饮料零食 · 7-Eleven · 银行卡1": category (or 资金往来 · purpose), merchant, payment.
    static func subtitle(_ candidate: ParsedTransactionCandidate, names: [UUID: String]) -> String {
        subtitleParts(candidate, names: names).joined(separator: " · ")
    }

    static func subtitleParts(_ candidate: ParsedTransactionCandidate, names: [UUID: String]) -> [String] {
        var parts: [String] = []
        switch candidate.type {
        case .personalExpense?, .personalIncome?:
            parts.append(candidate.category?.localizedName ?? String(localized: "分类待补充"))
        case .internalTransfer? where candidate.currency != nil:
            // 提示词 1.0: "兑换／转账 · DBS 卡 → 现金".
            let names = candidate.movements.map { $0.accountID.map { names[$0] ?? String(localized: "账户不可用") } ?? String(localized: "待选择") }
            parts.append(String(localized: "兑换／转账"))
            if !names.isEmpty { parts.append(names.joined(separator: " → ")) }
            return parts
        case .nonPersonalPayment? where candidate.currency != nil:
            parts.append(String(localized: "资金往来"))
            if let merchant = candidate.merchantOrLocation, !merchant.isEmpty { parts.append(merchant) }
            parts.append(paymentText(candidate, names: names))
            return parts
        case let type?:
            parts.append(String(localized: "资金往来 · \(LedgerPresentation.typeName(type))"))
        case nil:
            parts.append(String(localized: "类型待补充"))
        }
        if let merchant = candidate.merchantOrLocation, !merchant.isEmpty { parts.append(merchant) }
        if candidate.type == .personalExpense || candidate.type == .personalIncome || candidate.type == nil {
            parts.append(paymentText(candidate, names: names))
        }
        return parts
    }

    static func paymentText(_ candidate: ParsedTransactionCandidate, names: [UUID: String]) -> String {
        if candidate.paymentMethod == .rmb { return String(localized: "人民币支付") }
        let ids = candidate.movements.compactMap(\.accountID)
        // 3.3: one wording for "no account chosen" (was also 账户未知).
        if ids.isEmpty { return String(localized: "未指定账户") }
        return ids.map { names[$0] ?? String(localized: "账户不可用") }.joined(separator: AppText.listComma)
    }

    static func dayText(_ date: Date) -> String {
        AppDateFormat.string(date, "M月d日")
    }

    /// The movement lines of one candidate ("银行卡1 −2.60"); nil when none.
    static func movementLines(_ candidate: ParsedTransactionCandidate, names: [UUID: String]) -> [String] {
        candidate.movements.enumerated().map { index, movement in
            let name = movement.accountID.map { names[$0] ?? String(localized: "账户不可用") } ?? String(localized: "账户待选择")
            return movement.deltaCents.map {
                "\(name) \(AmountStyle.compact($0, currency: currency(of: candidate, movement: index)))"
            } ?? String(localized: "\(name) 金额待补充")
        }
    }

    /// The currency of one account change (提示词 1.0: a 兑换／转账's receiving
    /// end; 3.2: a personal record's change in the account's own currency).
    static func currency(of candidate: ParsedTransactionCandidate, movement index: Int) -> String {
        candidate.currency(ofMovement: index)
    }

    /// The figure on a candidate row: the personal amount, or (提示词 1.0) for a
    /// 3.0 兑换／转账 or 资金往来 the amount that moves; nil when unknown.
    static func rowAmount(_ candidate: ParsedTransactionCandidate) -> (text: String, cents: Int64)? {
        let code = candidate.currency ?? CurrencyTable.legacyCode
        if candidate.currency != nil, candidate.type == .internalTransfer || candidate.type == .nonPersonalPayment {
            guard let index = candidate.movements.firstIndex(where: { $0.deltaCents != nil }),
                  let delta = candidate.movements[index].deltaCents else { return nil }
            let shown = candidate.type == .internalTransfer ? Int64(clamping: delta.magnitude) : delta
            return (cardAmount(shown, currency: currency(of: candidate, movement: index)), 0)
        }
        return candidate.actualAmountCents.map { (cardAmount($0, currency: code), $0) }
    }

    /// Whether the actual amount and account changes differ (代付、转账、部分承担),
    /// in which case the 账户变化 area opens by itself.
    static func movementsDiffer(_ candidate: ParsedTransactionCandidate) -> Bool {
        guard !candidate.movements.isEmpty else { return false }
        if candidate.actualAmountCents == 0 { return true }
        return candidate.movements.count > 1
            || candidate.movements.contains { $0.deltaCents != nil && $0.deltaCents != candidate.actualAmountCents }
    }

    /// Group card title: candidate descriptions joined, or the original excerpt.
    static func groupTitle(_ snapshot: PendingCandidateSnapshot) -> String {
        let names = snapshot.candidates.map(\.transactionDescription).filter { !$0.isEmpty }
        return names.isEmpty ? PendingReviewController.excerpt(snapshot.source.originalText) : names.joined(separator: AppText.listComma)
    }

    /// 3.0: the one currency of a group's candidates (pre-3.0: SGD); nil when
    /// they differ, so amounts of different currencies are never added.
    static func groupCurrency(_ snapshot: PendingCandidateSnapshot) -> String? {
        let codes = Set(snapshot.candidates.map { $0.currency ?? CurrencyTable.legacyCode })
        return codes.count <= 1 ? (codes.first ?? CurrencyTable.legacyCode) : nil
    }

    /// Signed sum of known actual amounts; nil on overflow, when all unknown
    /// or when the candidates are in different currencies.
    static func groupTotal(_ snapshot: PendingCandidateSnapshot) -> Int64? {
        guard groupCurrency(snapshot) != nil else { return nil }
        var total: Int64 = 0
        var any = false
        for value in snapshot.candidates.compactMap(\.actualAmountCents) {
            let (next, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { return nil }
            total = next
            any = true
        }
        return any ? total : nil
    }

    /// "SGD 2.60" / "+SGD 500.00" / "SGD 0.00" in the 2.3 card style.
    static func cardAmount(_ cents: Int64, currency: String = CurrencyTable.legacyCode) -> String {
        (cents > 0 ? "+" : "") + AmountStyle.magnitude(cents, currency: currency)
    }
}
