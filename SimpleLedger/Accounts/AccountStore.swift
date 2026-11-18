import Foundation
import Observation
import SwiftData

/// Value-only editing keeps cancelled forms out of SwiftData's live objects.
struct AccountDraft: Equatable {
    var name = ""
    var type: SGDAccountType = .bank
    var aliases: [String] = []
    var initialBalanceText = "0.00"

    init() { }

    init(account: SGDAccount) {
        name = account.name
        type = account.type
        aliases = account.aliases
        initialBalanceText = SGDAmount.formatted(account.initialBalanceCents)
    }

    /// Opening balances allow zero and overdrafts, including Int64.min.
    func validatedBalance() throws -> Int64 {
        try SGDAmount.cents(from: initialBalanceText, allowsSign: true,
                            invalid: AccountError.invalidBalance, outOfRange: AccountError.balanceOutOfRange)
    }
}

struct AccountSnapshot: Identifiable, Equatable {
    let id: UUID
    let draft: AccountDraft
}

enum AccountError: LocalizedError {
    case missingName
    case invalidBalance
    case balanceOutOfRange
    case notFound
    case persistenceFailed

    var errorDescription: String? {
        switch self {
        case .missingName: "请填写账户名称。"
        case .invalidBalance: "请输入有效的 SGD 初始余额，最多保留两位小数；可为 0 或负数。"
        case .balanceOutOfRange: "初始余额超出可保存范围，请检查金额。"
        case .notFound: "该账户已不存在，请返回后刷新列表。"
        case .persistenceFailed: "账户保存失败，输入内容已保留，请重试。"
        }
    }
}

enum AccountStore {
    static func load(in container: ModelContainer) throws -> [AccountSnapshot] {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var descriptor = FetchDescriptor<SGDAccount>()
        descriptor.includePendingChanges = false
        return try context.fetch(descriptor).map {
            AccountSnapshot(id: $0.id, draft: AccountDraft(account: $0))
        }.sorted {
            if $0.draft.name != $1.draft.name { return $0.draft.name < $1.draft.name }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

/// One save session per form. No account deletion or transaction mutation is
/// performed here; references remain stable when metadata or opening amounts change.
@MainActor
@Observable
final class AccountSaver {
    private(set) var isSaving = false
    private(set) var savedID: UUID?
    private let newAccountID = UUID()
    private let persist: (ModelContext) throws -> Void

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    func save(_ draft: AccountDraft, id: UUID? = nil, in container: ModelContainer) throws -> UUID? {
        guard !isSaving, savedID == nil else { return nil }
        isSaving = true
        defer { isSaving = false }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw AccountError.missingName }
        let balance = try draft.validatedBalance()
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            let account: SGDAccount
            if let id {
                var descriptor = FetchDescriptor<SGDAccount>(predicate: #Predicate { $0.id == id })
                descriptor.fetchLimit = 1
                guard let existing = try context.fetch(descriptor).first else {
                    throw AccountError.notFound
                }
                account = existing
            } else {
                account = SGDAccount(id: newAccountID, name: name, type: draft.type)
                context.insert(account)
            }
            account.name = name
            account.type = draft.type
            account.aliases = draft.aliases
            account.initialBalanceCents = balance
            try persist(context)
            savedID = account.id
            return account.id
        } catch {
            context.rollback()
            if let accountError = error as? AccountError { throw accountError }
            throw AccountError.persistenceFailed
        }
    }
}
