import Foundation
import Observation
import SwiftData

/// One currency line usable for recording (a row of SGDAccount).
struct AccountSnapshot: Identifiable, Equatable {
    let id: UUID
    let groupID: UUID
    let name: String
    let type: SGDAccountType
    let aliases: [String]
    let currency: String
}

struct AccountLineSnapshot: Identifiable, Equatable {
    let id: UUID
    let currency: String
    let initialBalanceCents: Int64
}

/// An account as the user sees it: one card with its currency lines.
struct AccountGroupSnapshot: Identifiable, Equatable {
    /// The group ID (a pre-3.0 account's own row ID).
    let id: UUID
    let name: String
    let type: SGDAccountType
    let aliases: [String]
    /// Bank cards only.
    let primaryCurrency: String?
    /// Lines not deleted, in currency-table order (primary first for banks).
    let lines: [AccountLineSnapshot]
}

enum AccountError: LocalizedError, Equatable {
    case missingName
    case invalidBalance
    case balanceOutOfRange
    case notFound
    case persistenceFailed
    case missingCurrency
    case duplicateCurrency
    case missingPrimaryLine
    case singleCurrencyOnly
    /// Switching to a single-currency type while another line holds money.
    case otherCurrencyHasBalance(type: String, currency: String)

    var errorDescription: String? {
        switch self {
        case .missingName: String(localized: "请填写账户名称。")
        case .invalidBalance: String(localized: "请输入有效的初始余额，最多保留两位小数；可为 0。")
        case .balanceOutOfRange: String(localized: "初始余额超出可保存范围，请检查金额。")
        case .notFound: String(localized: "该账户已不存在，请返回后刷新列表。")
        case .persistenceFailed: String(localized: "账户保存失败，输入内容已保留，请重试。")
        case .missingCurrency: String(localized: "至少要有一个币种。")
        case .duplicateCurrency: String(localized: "同一个账户里每个币种只能有一行。")
        case .missingPrimaryLine: String(localized: "主币种那一行不能删除。")
        case .singleCurrencyOnly: String(localized: "交通卡和“其他”账户只能有一个币种。")
        case let .otherCurrencyHasBalance(type, currency): String(localized: "\(type)只能有一个币种，\(currency) 还有余额，不能切换。")
        }
    }
}

enum AccountStore {
    /// A line usable for recording: not deleted.
    static func isEntryLine(_ row: SGDAccount) -> Bool { !row.isDeleted }

    /// Lines usable for recording (every currency), sorted by account name.
    static func load(in container: ModelContainer) throws -> [AccountSnapshot] {
        try rows(in: container).filter { isEntryLine($0) }.map {
            AccountSnapshot(id: $0.id, groupID: $0.groupID, name: $0.name, type: $0.type,
                            aliases: $0.aliases, currency: $0.currencyCode)
        }.sorted {
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    /// Accounts not deleted, with their lines, sorted by name.
    static func groups(in container: ModelContainer) throws -> [AccountGroupSnapshot] {
        let active = try rows(in: container).filter { !$0.isDeleted }
        return Dictionary(grouping: active, by: \.groupID).compactMap { groupID, rows in
            group(groupID, rows: rows)
        }.sorted {
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    /// Every row's account name, deleted ones included, for showing history.
    static func names(in container: ModelContainer) throws -> [UUID: String] {
        Dictionary(try rows(in: container).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// Every row's currency, deleted ones included.
    static func currencies(in container: ModelContainer) throws -> [UUID: String] {
        Dictionary(try rows(in: container).map { ($0.id, $0.currencyCode) }, uniquingKeysWith: { first, _ in first })
    }

    static func group(_ groupID: UUID, rows: [SGDAccount]) -> AccountGroupSnapshot? {
        let active = rows.filter { !$0.isDeleted && $0.groupID == groupID }
        guard let first = active.min(by: { $0.id.uuidString < $1.id.uuidString }) else { return nil }
        let primary = first.primaryCurrencyCode
        let lines = active.map {
            AccountLineSnapshot(id: $0.id, currency: $0.currencyCode, initialBalanceCents: $0.initialBalanceCents)
        }.sorted { a, b in
            if (a.currency == primary) != (b.currency == primary) { return a.currency == primary }
            return CurrencyTable.order(a.currency) < CurrencyTable.order(b.currency)
        }
        return AccountGroupSnapshot(id: groupID, name: first.name, type: first.type, aliases: first.aliases,
                                    primaryCurrency: primary, lines: lines)
    }

    private static func rows(in container: ModelContainer) throws -> [SGDAccount] {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var descriptor = FetchDescriptor<SGDAccount>()
        descriptor.includePendingChanges = false
        return try context.fetch(descriptor)
    }
}

/// One save session per form. Never deletes a row or mutates a transaction:
/// removing a currency line or the account only marks rows deleted, so
/// history keeps its references (3.0, 用户确认).
@MainActor
@Observable
final class AccountSaver {
    private(set) var isSaving = false
    private(set) var savedID: UUID?
    private let persist: (ModelContext) throws -> Void

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    /// 3.0: a cash account saved without a name is called "现金"; when another
    /// account (not deleted) already has that name, "现金 2", "现金 3", … so
    /// AI transcription and history can still tell accounts apart by name.
    static func defaultCashName(taken: Set<String>) -> String {
        let base = SGDAccountType.cash.localizedName
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    /// Creates (groupID nil) or updates an account and returns its group ID.
    func save(_ draft: AccountDraft, groupID: UUID? = nil, in container: ModelContainer,
              now: Date = .now) throws -> UUID? {
        guard !isSaving, savedID == nil else { return nil }
        isSaving = true
        defer { isSaving = false }
        let typedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typedName.isEmpty || draft.type == .cash else { throw AccountError.missingName }
        let balances = try draft.validatedBalances()
        let primary = draft.type.hasPrimaryCurrency ? draft.primaryCurrency : nil
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            var descriptor = FetchDescriptor<SGDAccount>()
            descriptor.includePendingChanges = false
            let all = try context.fetch(descriptor)
            let target = groupID ?? draft.lines[0].id
            let existing = all.filter { $0.groupID == target }
            let name = typedName.isEmpty
                ? Self.defaultCashName(taken: Set(all.filter { !$0.isDeleted && $0.groupID != target }.map(\.name)))
                : typedName
            if groupID != nil, !existing.contains(where: { !$0.isDeleted }) { throw AccountError.notFound }
            let keep = Set(draft.lines.map(\.id))
            for row in existing where !row.isDeleted && !keep.contains(row.id) {
                row.deletedAt = now
            }
            for line in draft.lines {
                if let row = existing.first(where: { $0.id == line.id && !$0.isDeleted }) {
                    row.initialBalanceCents = balances[line.id]!
                } else {
                    context.insert(SGDAccount(id: line.id, name: name, type: draft.type, aliases: draft.aliases,
                                              initialBalanceCents: balances[line.id]!, currencyCode: line.currency,
                                              groupID: target, primaryCurrencyCode: primary))
                }
            }
            for row in existing {
                row.setGroupDetails(name: name, type: draft.type, aliases: draft.aliases, primaryCurrencyCode: primary)
            }
            // 3.0: a new or corrected opening amount may not push a line negative.
            let lineIDs = Set(existing.filter { !$0.isDeleted }.map(\.id))
            let added = draft.lines.filter { !lineIDs.contains($0.id) }
            try BalanceGuard.check(container, action: String(localized: "保存这个初始余额"),
                                   openings: balances.filter { keep.contains($0.key) },
                                   newLines: Dictionary(uniqueKeysWithValues: added.map { ($0.id, (name: name, currency: $0.currency)) }))
            try persist(context)
            savedID = target
            return target
        } catch {
            context.rollback()
            if let accountError = error as? AccountError { throw accountError }
            if let balance = error as? BalanceGuardError { throw balance }
            throw AccountError.persistenceFailed
        }
    }

    /// Marks every line of the account deleted. Its money leaves the totals;
    /// its transactions stay and keep showing its name.
    func delete(groupID: UUID, in container: ModelContainer, now: Date = .now) throws {
        guard !isSaving, savedID == nil else { return }
        isSaving = true
        defer { isSaving = false }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            var descriptor = FetchDescriptor<SGDAccount>()
            descriptor.includePendingChanges = false
            let rows = try context.fetch(descriptor).filter { $0.groupID == groupID && !$0.isDeleted }
            guard !rows.isEmpty else { throw AccountError.notFound }
            for row in rows { row.deletedAt = now }
            try persist(context)
            savedID = groupID
        } catch {
            context.rollback()
            if let accountError = error as? AccountError { throw accountError }
            throw AccountError.persistenceFailed
        }
    }
}
