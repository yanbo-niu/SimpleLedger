import SwiftUI

enum AppDestination: String, CaseIterable, Identifiable {
    case ledger = "账本"
    case accounts = "账户"
    case settings = "设置"

    var id: Self { self }

    var systemImage: String {
        switch self {
        case .ledger: "book.closed"
        case .accounts: "creditcard"
        case .settings: "gearshape"
        }
    }
}
