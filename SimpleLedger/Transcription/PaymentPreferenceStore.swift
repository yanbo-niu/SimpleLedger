import Foundation
import SwiftData

/// This is only a local preference switch, never a network or ledger operation.
@MainActor
final class PaymentHabitSettings {
    static let preferenceKey = "transcription.rememberPaymentHabits"
    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    var isEnabled: Bool {
        get { defaults.object(forKey: Self.preferenceKey) == nil || defaults.bool(forKey: Self.preferenceKey) }
        set { defaults.set(newValue, forKey: Self.preferenceKey) }
    }

    static func live() -> PaymentHabitSettings {
        #if DEBUG
        let process = ProcessInfo.processInfo
        let isolatedID: String?
        if process.arguments.contains("-stage14-account-test"),
           let value = process.environment["STAGE14_STORE_ID"], let id = UUID(uuidString: value) {
            isolatedID = id.uuidString
        } else if process.arguments.contains("-stage20-settings-test"),
                  let value = process.environment["STAGE20_SETTINGS_ID"], let id = UUID(uuidString: value) {
            isolatedID = id.uuidString
        } else if Stage15TestIsolation.isTestLaunch {
            isolatedID = testProcessID
        } else {
            isolatedID = nil
        }
        if let isolatedID, let defaults = UserDefaults(suiteName: "PaymentHabits.Tests.\(isolatedID)") {
            return PaymentHabitSettings(defaults: defaults)
        }
        #endif
        return PaymentHabitSettings(defaults: .standard)
    }

    #if DEBUG
    private static let testProcessID = UUID().uuidString
    #endif
}

/// Only these coarse, approved semantic contexts may be shared at transcription.
/// No source text, merchant, amount, balance, transaction ID or date is projected.
struct PaymentPreferenceSummary: Equatable {
    let transactionType: TransactionType
    let category: TransactionCategory?
    let accountID: UUID
    let accountType: SGDAccountType
    let direction: String
    let correctedCount: Int
    let approvedCount: Int
    let score: Int
}

enum PaymentPreferenceError: LocalizedError {
    case clearFailed

    var errorDescription: String? {
        String(localized: "未能确认支付习惯已清除，请重试。原文、账本和账户均保留。")
    }
}

/// Compact evidence lives on the retained candidate, in the same SwiftData save
/// as its approval receipt. No second write, backfill, cache or AI call can learn
/// from an unsuccessful approval. Cleared evidence is never reconstructed.
@MainActor
final class PaymentPreferenceStore {
    private let settings: PaymentHabitSettings
    private let now: () -> Date

    init(settings: PaymentHabitSettings? = nil, now: @escaping () -> Date = { .now }) {
        self.settings = settings ?? .live()
        self.now = now
    }

    /// Ignore amount-only and text edits. Sorting also makes two slot reorderings
    /// equivalent; a changed channel, identity or direction remains meaningful.
    nonisolated static func selectionSignature(paymentMethod: PaymentMethod?, movements: [ParsedAccountMovement]) -> String {
        let parts = movements.map { movement in
            "\(movement.accountID?.uuidString ?? "unknown"):\(direction(movement.deltaCents))"
        }.sorted()
        return ([paymentMethod?.rawValue ?? "unspecified"] + parts).joined(separator: "|")
    }

    func stageApproval(rows: [PendingTransactionCandidate], candidates: [ParsedTransactionCandidate],
                       group: PendingCandidateGroup, accounts: [SGDAccount], in context: ModelContext) throws {
        guard settings.isEnabled, group.modelContext === context,
              group.hasValidCompletionReceipt, group.ambiguities.isEmpty,
              group.validationStatusRaw == CandidateValidationState.awaitingConfirmation,
              let approvalID = group.approvalID,
              rows.map(\.id) == group.candidateIDs,
              candidates.map(\.id) == group.candidateIDs else { return }
        let accountMap = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (row, candidate) in zip(rows, candidates) {
            guard row.modelContext === context, row.groupID == group.id,
                  row.sourceRawEntryID == group.sourceRawEntryID,
                  row.paymentPreferenceData == nil,
                  let baseline = row.originalPaymentSelection, Self.validBaseline(baseline),
                  let evidence = Self.evidence(for: candidate, approvalID: approvalID,
                                              baseline: baseline, accounts: accountMap) else { continue }
            row.paymentPreferenceData = try JSONEncoder().encode(evidence)
        }
    }

    func summaries(in container: ModelContainer, accounts: [ParsingAccount]) throws -> [PaymentPreferenceSummary] {
        guard settings.isEnabled else { return [] }
        let reference = now()
        guard reference.timeIntervalSinceReferenceDate.isFinite else { return [] }
        let earliest = reference.addingTimeInterval(-90 * 86_400)
        let context = Self.context(container)
        var groupQuery = FetchDescriptor<PendingCandidateGroup>()
        groupQuery.includePendingChanges = false
        var rowQuery = FetchDescriptor<PendingTransactionCandidate>()
        rowQuery.includePendingChanges = false
        let groups = try context.fetch(groupQuery)
        let rows = try context.fetch(rowQuery)
        let transactions = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
        // 3.5: a record stores the currency line, a candidate the account.
        let accountOfLine = Dictionary(try context.fetch(FetchDescriptor<SGDAccount>()).map { ($0.id, $0.groupID) },
                                       uniquingKeysWith: { first, _ in first })
        let groupMap = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let transactionMap = Dictionary(transactions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let accountMap = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rowsByGroup = Dictionary(grouping: rows, by: \.groupID)
        let intactGroups = Set(groups.compactMap { group -> UUID? in
            guard group.hasValidCompletionReceipt, group.ambiguities.isEmpty,
                  group.validationStatusRaw == CandidateValidationState.awaitingConfirmation,
                  (try? PendingCandidateReader.snapshot(group, candidates: rowsByGroup[group.id] ?? [])) != nil else { return nil }
            return group.id
        })
        var samples: [Sample] = []
        for row in rows {
            guard let data = row.paymentPreferenceData, data.count <= 1024,
                  let evidence = try? JSONDecoder().decode(Evidence.self, from: data), evidence.version == 1,
                  let group = groupMap[row.groupID], intactGroups.contains(group.id),
                  evidence.approvalID == group.approvalID,
                  row.sourceRawEntryID == group.sourceRawEntryID,
                  let approvedAt = group.approvedAt, approvedAt >= earliest, approvedAt <= reference,
                  let position = group.approvedCandidateIDs?.firstIndex(of: row.id),
                  let transactionID = group.postedTransactionIDs?[position],
                  let transaction = transactionMap[transactionID], FinancialLedgerReader.isApproved(transaction),
                  transaction.sourceRawEntryID == group.sourceRawEntryID,
                  let account = accountMap[evidence.accountID], account.type == evidence.accountType,
                  let baseline = row.originalPaymentSelection, Self.validBaseline(baseline),
                  let candidate = try? row.snapshot(),
                  let current = Self.evidence(for: candidate, approvalID: evidence.approvalID,
                                             baseline: baseline, accounts: [:],
                                             accountType: evidence.accountType),
                  current.sameChoice(as: evidence), current.corrected == evidence.corrected,
                  Self.matches(transaction, evidence: evidence, accountOfLine: accountOfLine) else { continue }
            samples.append(Sample(groupID: group.id, approvedAt: approvedAt, evidence: evidence))
        }

        // Recency is bounded per semantic context, not across all spending. A
        // long paragraph cannot count as many independent repetitions of a habit.
        samples.sort {
            if $0.approvedAt != $1.approvedAt { return $0.approvedAt > $1.approvedAt }
            if $0.groupID != $1.groupID { return $0.groupID.uuidString < $1.groupID.uuidString }
            if $0.evidence.corrected != $1.evidence.corrected { return $0.evidence.corrected }
            return $0.evidence.accountID.uuidString < $1.evidence.accountID.uuidString
        }
        var groupsByContext: [String: Set<UUID>] = [:]
        var choicesInGroup: Set<String> = []
        var counts: [String: Counts] = [:]
        for sample in samples {
            let evidence = sample.evidence
            let contextKey = evidence.contextKey
            var seen = groupsByContext[contextKey, default: []]
            if !seen.contains(sample.groupID) && seen.count >= 12 { continue }
            seen.insert(sample.groupID)
            groupsByContext[contextKey] = seen
            // Competing choices in the same group are retained but each choice
            // contributes at most once, favoring an actual correction.
            let key = contextKey + "|" + evidence.accountID.uuidString
            let groupChoice = sample.groupID.uuidString + "|" + key
            guard choicesInGroup.insert(groupChoice).inserted else { continue }
            var value = counts[key] ?? Counts(evidence: evidence, latest: sample.approvedAt)
            if evidence.corrected { value.corrected += 1 } else { value.unchanged += 1 }
            counts[key] = value
        }
        // The cap must never hide a competing account in a selected context.
        // If a whole context cannot fit, omit it instead of manufacturing a
        // preference by truncating only its less recent or stronger alternative.
        let contexts = Dictionary(grouping: counts.values, by: { $0.evidence.contextKey }).values.sorted {
            let left = $0.map(\.latest).max()!, right = $1.map(\.latest).max()!
            if left != right { return left > right }
            return $0[0].evidence.contextKey < $1[0].evidence.contextKey
        }
        var selected: [Counts] = []
        for values in contexts where selected.count + values.count <= 24 {
            selected.append(contentsOf: values.sorted { $0.key < $1.key })
        }
        return selected.map {
            PaymentPreferenceSummary(transactionType: $0.evidence.transactionType,
                category: $0.evidence.category, accountID: $0.evidence.accountID,
                accountType: $0.evidence.accountType, direction: $0.evidence.direction,
                correctedCount: $0.corrected, approvedCount: $0.unchanged,
                score: $0.corrected * 4 + $0.unchanged)
        }
    }

    /// Only optional memory metadata changes. Candidate versions, approval
    /// receipts, formal records, originals and configured accounts remain intact.
    func clear(in container: ModelContainer,
               persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        let context = Self.context(container)
        do {
            let rows = try Self.rememberedRows(in: context)
            guard !rows.isEmpty else { return }
            for row in rows { row.paymentPreferenceData = nil }
            try persist(context)
        } catch {
            context.rollback()
            // The caller may have lost acknowledgement after a successful save.
            if let remaining = try? Self.rememberedRows(in: Self.context(container)), remaining.isEmpty { return }
            throw PaymentPreferenceError.clearFailed
        }
    }

    private struct Evidence: Codable {
        let version: Int
        let approvalID: UUID
        let transactionType: TransactionType
        let category: TransactionCategory?
        let accountID: UUID
        let accountType: SGDAccountType
        let direction: String
        let corrected: Bool

        var contextKey: String {
            transactionType.rawValue + "|" + (category?.rawValue ?? "none") + "|" + direction
        }

        func sameChoice(as other: Evidence) -> Bool {
            transactionType == other.transactionType && category == other.category
                && accountID == other.accountID && accountType == other.accountType && direction == other.direction
        }
    }

    private struct Sample {
        let groupID: UUID
        let approvedAt: Date
        let evidence: Evidence
    }

    private struct Counts {
        let evidence: Evidence
        let latest: Date
        var corrected = 0
        var unchanged = 0
        var key: String { evidence.contextKey + "|" + evidence.accountID.uuidString }
    }

    private static func evidence(for candidate: ParsedTransactionCandidate, approvalID: UUID,
                                 baseline: String, accounts: [UUID: SGDAccount],
                                 accountType: SGDAccountType? = nil) -> Evidence? {
        guard candidate.ambiguities.isEmpty, candidate.transactionDate != nil,
              let type = candidate.type,
              [.personalExpense, .personalIncome, .nonPersonalPayment].contains(type),
              candidate.paymentMethod == .sgdAccount, candidate.movements.count == 1,
              let movement = candidate.movements.first, let id = movement.accountID,
              let delta = movement.deltaCents, delta != 0,
              let kind = accounts[id]?.type ?? accountType,
              (try? CandidateReviewValidation.financials(candidate)) != nil else { return nil }
        return Evidence(version: 1, approvalID: approvalID, transactionType: type,
                        category: candidate.category, accountID: id, accountType: kind,
                        direction: direction(delta),
                        corrected: baseline != selectionSignature(paymentMethod: candidate.paymentMethod,
                                                                  movements: candidate.movements))
    }

    private static func matches(_ transaction: LedgerTransaction, evidence: Evidence,
                                accountOfLine: [UUID: UUID]) -> Bool {
        guard transaction.type == evidence.transactionType, transaction.category == evidence.category,
              let financials = try? transaction.readFinancials(), financials.paymentMethod == .sgdAccount,
              financials.movements.count == 1, let movement = financials.movements.first else { return false }
        return (accountOfLine[movement.accountID] ?? movement.accountID) == evidence.accountID && direction(movement.deltaCents) == evidence.direction
    }

    private nonisolated static func direction(_ delta: Int64?) -> String {
        guard let delta else { return "unknown" }
        return delta < 0 ? "outflow" : delta > 0 ? "inflow" : "zero"
    }

    private nonisolated static func validBaseline(_ value: String) -> Bool {
        if value == "manual" { return true }
        let components = value.split(separator: "|", omittingEmptySubsequences: false)
        guard (1...3).contains(components.count),
              ["sgdAccount", "rmb", "unspecified"].contains(String(components[0])) else { return false }
        return components.dropFirst().allSatisfy { movement in
            let fields = movement.split(separator: ":", omittingEmptySubsequences: false)
            return fields.count == 2
                && (fields[0] == "unknown" || UUID(uuidString: String(fields[0])) != nil)
                && ["inflow", "outflow", "zero", "unknown"].contains(String(fields[1]))
        }
    }

    private static func rememberedRows(in context: ModelContext) throws -> [PendingTransactionCandidate] {
        var descriptor = FetchDescriptor<PendingTransactionCandidate>(predicate: #Predicate { $0.paymentPreferenceData != nil })
        descriptor.includePendingChanges = false
        return try context.fetch(descriptor)
    }

    private static func context(_ container: ModelContainer) -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }
}
