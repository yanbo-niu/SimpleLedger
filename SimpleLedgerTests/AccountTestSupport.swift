import Foundation
import SwiftData
@testable import SimpleLedger

/// Pre-3.0 tests work with single-currency (SGD) accounts. These test-only
/// helpers keep their wording: the draft's first line is its SGD line.
extension AccountDraft {
    var initialBalanceText: String {
        get { lines[0].initialBalanceText }
        set { setBalanceText(newValue, for: lines[0].id) }
    }

    func validatedBalance() throws -> Int64 { try validatedBalances()[lines[0].id]! }
}

extension AccountSaver {
    func save(_ draft: AccountDraft, id: UUID?, in container: ModelContainer) throws -> UUID? {
        try save(draft, groupID: id, in: container)
    }
}

/// The editable draft of an account, as the editor opens it.
@MainActor
func accountDraft(_ groupID: UUID, in container: ModelContainer) throws -> AccountDraft? {
    try AccountStore.groups(in: container).first { $0.id == groupID }.map { AccountDraft(group: $0) }
}
