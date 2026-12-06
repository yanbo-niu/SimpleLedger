import SwiftUI

enum AppDestination: String, CaseIterable, Identifiable {
    case history = "历史记录"
    case ledger = "账本"
    /// The ledger opened on "昨天", reached from the home yesterday row.
    case yesterdayLedger = "昨天账本"
    case accounts = "账户"
    case settings = "设置"

    var id: Self { self }

    /// On-screen title; the raw value stays the Chinese name.
    var title: String {
        switch self {
        case .history: String(localized: "历史记录")
        case .ledger: String(localized: "账本")
        case .yesterdayLedger: String(localized: "昨天账本")
        case .accounts: String(localized: "page.accounts", defaultValue: "账户")
        case .settings: String(localized: "设置")
        }
    }

    /// History is reached from the home screen's own bar, so the toolbar omits it.
    static let toolbarItems: [AppDestination] = [.ledger, .accounts, .settings]

    var systemImage: String {
        switch self {
        case .history: "clock.arrow.circlepath"
        case .ledger, .yesterdayLedger: "book.closed"
        case .accounts: "creditcard"
        case .settings: "gearshape"
        }
    }
}
