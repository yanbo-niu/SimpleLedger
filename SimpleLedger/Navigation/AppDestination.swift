import SwiftUI

enum AppDestination: String, CaseIterable, Identifiable {
    case history = "历史记录"
    case ledger = "账本"
    case accounts = "账户"
    case settings = "设置"

    var id: Self { self }

    /// History is reached from the home screen's own bar, so the toolbar omits it.
    static let toolbarItems: [AppDestination] = [.ledger, .accounts, .settings]

    var systemImage: String {
        switch self {
        case .history: "clock.arrow.circlepath"
        case .ledger: "book.closed"
        case .accounts: "creditcard"
        case .settings: "gearshape"
        }
    }
}
