import Foundation
import Observation
import SwiftData

/// One pending group shown inline in the 待确认 section. `blockReason` comes
/// from a read-only `prepareApproval` dry run, i.e. the exact final checks the
/// approval itself repeats; nothing here is a second validation rule.
struct PendingReviewGroup: Identifiable {
    let sourceID: UUID
    let snapshot: PendingCandidateSnapshot
    let aiSummary: String?
    let blockReason: String?

    var id: UUID { sourceID }
    var isApprovable: Bool { blockReason == nil }
}

/// A frozen batch: every request carries the group revision it was prepared
/// for, and approval replays each one through the existing idempotent store.
struct PendingBatchApproval: Identifiable {
    let id = UUID()
    let requests: [CandidateApprovalRequest]
    var groupCount: Int { requests.count }
    var candidateCount: Int { requests.reduce(0) { $0 + $1.count } }
}

/// State and actions for inline review, single/swipe approval and batch
/// approval. Every write goes through `CandidateReviewStore`; this type never
/// creates transactions, candidates or receipts itself.
@MainActor
@Observable
final class PendingReviewController {
    private(set) var groups: [PendingReviewGroup] = []
    private(set) var accountNames: [UUID: String] = [:]
    var editingSession: CandidateEditingSession?
    var pendingApproval: CandidateApprovalRequest?
    var showsApproval = false
    var pendingBatch: PendingBatchApproval?
    var showsBatchApproval = false
    var pendingDeletion: PendingCandidateDeletion?
    var showsDeletion = false
    var resolution: (groupID: UUID, revision: Int)?
    var showsResolution = false
    var errorMessage: String?
    var resultMessage: String?
    private let store: CandidateReviewStore

    init(store: CandidateReviewStore? = nil) {
        self.store = store ?? CandidateReviewStore()
    }

    func group(for sourceID: UUID) -> PendingReviewGroup? { groups.first { $0.sourceID == sourceID } }

    /// Re-reads committed groups for the visible pending originals.
    func load(sourceIDs: [UUID], in container: ModelContainer) {
        accountNames = Dictionary((try? AccountStore.load(in: container))?.map { ($0.id, $0.draft.name) } ?? [],
                                  uniquingKeysWith: { first, _ in first })
        groups = sourceIDs.compactMap { sourceID in
            guard let snapshot = try? PendingCandidateReader.load(sourceID: sourceID, in: container),
                  !snapshot.isCompleted else { return nil }
            var reason: String?
            do {
                _ = try store.prepareApproval(groupID: snapshot.id, expectedRevision: snapshot.revision, in: container)
            } catch {
                reason = Self.blockText(error, snapshot: snapshot)
            }
            return PendingReviewGroup(sourceID: sourceID, snapshot: snapshot,
                                      aiSummary: store.summary(for: snapshot), blockReason: reason)
        }
    }

    // MARK: Single group approval (button or swipe): original confirmation.

    func prepareApproval(_ group: PendingReviewGroup, in container: ModelContainer) {
        cancelConfirmations()
        do {
            pendingApproval = try store.prepareApproval(groupID: group.snapshot.id,
                                                        expectedRevision: group.snapshot.revision, in: container)
            showsApproval = true
        } catch { errorMessage = error.localizedDescription }
    }

    func approve(_ request: CandidateApprovalRequest, in container: ModelContainer) {
        guard pendingApproval?.id == request.id else { return }
        // Consume the confirmation before writing so queued taps cannot repeat it.
        pendingApproval = nil
        do { _ = try store.approve(request, in: container) }
        catch { errorMessage = error.localizedDescription }
    }

    // MARK: Batch approval: each group re-prepared, confirmed together, approved one by one.

    func prepareBatch(sourceIDs: [UUID], in container: ModelContainer) {
        cancelConfirmations()
        load(sourceIDs: groups.map(\.sourceID), in: container)
        var requests: [CandidateApprovalRequest] = []
        var skipped = 0
        for group in groups where sourceIDs.contains(group.sourceID) {
            if let request = try? store.prepareApproval(groupID: group.snapshot.id,
                                                        expectedRevision: group.snapshot.revision, in: container) {
                requests.append(request)
            } else {
                skipped += 1
            }
        }
        guard !requests.isEmpty else {
            errorMessage = "所选的组已变化或仍需补充，没有可以批准的组。尚未入账。"
            return
        }
        if skipped > 0 {
            resultMessage = "有 \(skipped) 组已变化或仍需补充，未加入本次批准。"
        }
        pendingBatch = PendingBatchApproval(requests: requests)
        showsBatchApproval = true
    }

    /// Each group is its own atomic, idempotent approval. A failure leaves that
    /// group pending and never affects groups already approved.
    @discardableResult
    func approveBatch(_ batch: PendingBatchApproval, in container: ModelContainer) -> Int {
        guard pendingBatch?.id == batch.id else { return 0 }
        pendingBatch = nil
        var succeeded = 0
        var failures: [String] = []
        for request in batch.requests {
            do {
                _ = try store.approve(request, in: container)
                succeeded += 1
            } catch {
                let text = groups.first { $0.snapshot.id == request.groupID }?.snapshot.source.originalText ?? "一组记录"
                failures.append("「\(Self.excerpt(text))」：\(error.localizedDescription)")
            }
        }
        if failures.isEmpty {
            resultMessage = "已批准 \(succeeded) 组，已入账。"
        } else {
            resultMessage = "已批准 \(succeeded) 组；\(failures.count) 组未批准，仍保留待确认：\n" + failures.joined(separator: "\n")
        }
        return succeeded
    }

    // MARK: Candidate edits (immediately persisted with revision checks).

    func edit(_ candidate: ParsedTransactionCandidate, in group: PendingReviewGroup) {
        cancelConfirmations()
        editingSession = CandidateEditingSession(groupID: group.snapshot.id, revision: group.snapshot.revision,
                                                 source: group.snapshot.source,
                                                 draft: CandidateEditDraft(candidate: candidate), isNew: false)
    }

    func add(to group: PendingReviewGroup) {
        cancelConfirmations()
        editingSession = CandidateEditingSession(groupID: group.snapshot.id, revision: group.snapshot.revision,
                                                 source: group.snapshot.source,
                                                 draft: CandidateEditDraft(source: group.snapshot.source), isNew: true)
    }

    func prepareDeletion(_ candidate: ParsedTransactionCandidate, in group: PendingReviewGroup) {
        cancelConfirmations()
        pendingDeletion = PendingCandidateDeletion(groupID: group.snapshot.id, revision: group.snapshot.revision,
                                                   candidateID: candidate.id,
                                                   description: candidate.transactionDescription)
        showsDeletion = true
    }

    func remove(_ request: PendingCandidateDeletion, in container: ModelContainer) {
        guard pendingDeletion?.candidateID == request.candidateID else { return }
        pendingDeletion = nil
        do {
            try store.removeCandidate(groupID: request.groupID, expectedRevision: request.revision,
                                      candidateID: request.candidateID, in: container)
        } catch { errorMessage = error.localizedDescription }
    }

    func prepareResolution(_ group: PendingReviewGroup) {
        cancelConfirmations()
        resolution = (group.snapshot.id, group.snapshot.revision)
        showsResolution = true
    }

    func resolve(in container: ModelContainer) {
        guard let resolution else { return }
        self.resolution = nil
        do {
            try store.resolveGroupAmbiguities(groupID: resolution.groupID, expectedRevision: resolution.revision,
                                              in: container)
        } catch { errorMessage = error.localizedDescription }
    }

    func cancelConfirmations() {
        showsApproval = false
        pendingApproval = nil
        showsBatchApproval = false
        pendingBatch = nil
        showsDeletion = false
        pendingDeletion = nil
        showsResolution = false
        resolution = nil
    }

    // MARK: Presentation text

    private static func blockText(_ error: Error, snapshot: PendingCandidateSnapshot) -> String {
        if (error as? CandidateReviewError) == .unresolved || (error as? CandidateReviewError) == .invalidCandidate {
            if let index = snapshot.candidates.firstIndex(where: CandidatePresentation.needsSupplement) {
                return "候选\(CandidatePresentation.ordinal(index + 1))需要补充"
            }
            return snapshot.ambiguities.isEmpty ? "还有信息需要补充" : "整组还有疑问待确认"
        }
        return error.localizedDescription
    }

    static func excerpt(_ text: String) -> String {
        text.count > 16 ? String(text.prefix(16)) + "…" : text
    }
}

struct PendingCandidateDeletion {
    let groupID: UUID
    let revision: Int
    let candidateID: UUID
    let description: String
}

/// Read-only text for candidate cards.
enum CandidatePresentation {
    static func ordinal(_ number: Int) -> String {
        let digits = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        return number <= 10 ? digits[number] : "\(number)"
    }

    static func needsSupplement(_ candidate: ParsedTransactionCandidate) -> Bool {
        !candidate.ambiguities.isEmpty || candidate.actualAmountCents == nil || candidate.transactionDate == nil
            || candidate.type == nil || candidate.movements.contains { $0.accountID == nil || $0.deltaCents == nil }
    }

    static func subtitle(_ candidate: ParsedTransactionCandidate) -> String {
        var parts: [String] = []
        switch candidate.type {
        case .personalExpense?, .personalIncome?:
            parts.append(candidate.category?.displayName ?? "分类待补充")
        case let type?:
            parts.append("资金往来 · " + LedgerPresentation.typeName(type))
        case nil:
            parts.append("类型待补充")
        }
        if let merchant = candidate.merchantOrLocation, !merchant.isEmpty { parts.append(merchant) }
        parts.append(candidate.transactionDate.map(dayText) ?? "日期待补充")
        return parts.joined(separator: " · ")
    }

    static func dayText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.dateFormat = "M月d日"
        return formatter.string(from: date)
    }

    /// nil when no SGD account is chosen where one is required.
    static func movementText(_ candidate: ParsedTransactionCandidate, names: [UUID: String]) -> String? {
        if candidate.movements.isEmpty {
            switch candidate.paymentMethod {
            case .rmb?: return "人民币支付，不动账户"
            case .sgdAccount?: return nil
            case nil: return "未指定账户"
            }
        }
        var parts: [String] = []
        for movement in candidate.movements {
            guard let id = movement.accountID else { return nil }
            let name = names[id] ?? "账户不可用"
            parts.append(movement.deltaCents.map { "\(name) \(AmountStyle.compact($0))" } ?? "\(name) 金额待补充")
        }
        return parts.joined(separator: "，")
    }

    /// Group card title: candidate descriptions joined, or the original excerpt.
    static func groupTitle(_ snapshot: PendingCandidateSnapshot) -> String {
        let names = snapshot.candidates.map(\.transactionDescription).filter { !$0.isEmpty }
        return names.isEmpty ? PendingReviewController.excerpt(snapshot.source.originalText) : names.joined(separator: "、")
    }

    /// Signed sum of known actual amounts; nil on overflow or when all unknown.
    static func groupTotal(_ snapshot: PendingCandidateSnapshot) -> Int64? {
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

    static func groupPaymentText(_ snapshot: PendingCandidateSnapshot, names: [UUID: String]) -> String {
        var seen: [String] = []
        for candidate in snapshot.candidates {
            let text: String
            if let id = candidate.movements.first?.accountID { text = names[id] ?? "SGD 账户" }
            else if candidate.paymentMethod == .rmb { text = "人民币支付" }
            else { text = "未指定账户" }
            if !seen.contains(text) { seen.append(text) }
        }
        return seen.joined(separator: "、")
    }
}
