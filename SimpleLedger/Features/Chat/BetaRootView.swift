import SwiftData
import SwiftUI

/// Beta 版的四个入口。
enum ChatTab: String, CaseIterable, Identifiable {
    case record, ledger, accounts, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .record: String(localized: "记录")
        case .ledger: AppDestination.ledger.title
        case .accounts: AppDestination.accounts.title
        case .settings: AppDestination.settings.title
        }
    }

    var systemImage: String {
        switch self {
        case .record: "pencil"
        case .ledger: AppDestination.ledger.systemImage
        case .accounts: AppDestination.accounts.systemImage
        case .settings: AppDestination.settings.systemImage
        }
    }

    /// Larger than the bar's own size, as there is no text under it. Drawn as
    /// a plain picture: the bar turns a symbol into its filled form.
    var icon: UIImage {
        let size = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        guard let symbol = UIImage(systemName: systemImage, withConfiguration: size) else { return UIImage() }
        return UIGraphicsImageRenderer(size: symbol.size).image { _ in symbol.draw(at: .zero) }
            .withRenderingMode(.alwaysTemplate)
    }
}

/// Beta 版的外框：系统底栏和四个入口的页面。账本、账户、设置就是经典版的页面。
struct BetaRootView: View {
    @Binding var tab: ChatTab
    @Environment(\.modelContext) private var modelContext
    @State private var chat = ChatController()
    @State private var otherAI = OtherAITranscription.shared
    @State private var route = DailyNotificationRoute.shared

    var body: some View {
        TabView(selection: $tab) {
            entry(.record) { ChatView(chat: chat) }
            entry(.ledger) { NavigationStack { LedgerView() } }
            entry(.accounts) { NavigationStack { AccountsView() } }
            entry(.settings) { NavigationStack { SettingsView() } }
        }
        // The chosen entry has the text colour; blue is for the next step only.
        .tint(.primary)
        .onChange(of: otherAI.opensReview, initial: true) { _, opens in
            guard opens else { return }
            otherAI.opensReview = false
            openChat()
        }
        .onChange(of: chat.opensSettings) { _, opens in
            guard opens else { return }
            chat.opensSettings = false
            tab = .settings
        }
        .onChange(of: route.opensChat, initial: true) { _, opens in
            guard opens else { return }
            route.opensChat = false
            openChat()
        }
    }

    /// Icon only; the name is for VoiceOver.
    private func entry<Page: View>(_ tab: ChatTab, @ViewBuilder page: @escaping () -> Page) -> some TabContent<ChatTab> {
        Tab(value: tab) {
            page().tint(Color.blue)
        } label: {
            Image(uiImage: tab.icon).accessibilityLabel(tab.title)
        }
    }

    private func openChat() {
        tab = .record
        chat.load(in: modelContext.container)
        chat.showEnd()
    }
}
