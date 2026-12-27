import SwiftData
import SwiftUI

/// Beta 版的外框：四个入口的页面和底部那一块。账本、账户、设置就是经典版的页面。
struct BetaRootView: View {
    @Binding var tab: ChatTab
    @Environment(\.modelContext) private var modelContext
    @State private var chat = ChatController()
    /// Another page's own keyboard (search, forms) covers the entries.
    @State private var hidesEntries = false
    @State private var otherAI = OtherAITranscription.shared
    @State private var route = DailyNotificationRoute.shared

    var body: some View {
        page
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if tab == .record || !hidesEntries {
                    ChatBottomBar(chat: chat, tab: $tab)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                hidesEntries = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                hidesEntries = false
            }
            .onChange(of: otherAI.opensReview, initial: true) { _, opens in
                guard opens else { return }
                otherAI.opensReview = false
                openChat()
            }
            .onChange(of: route.opensChat, initial: true) { _, opens in
                guard opens else { return }
                route.opensChat = false
                openChat()
            }
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .record: ChatView(chat: chat)
        case .ledger: NavigationStack { LedgerView() }
        case .accounts: NavigationStack { AccountsView() }
        case .settings: NavigationStack { SettingsView() }
        }
    }

    private func openChat() {
        tab = .record
        chat.load(in: modelContext.container)
        chat.showEnd()
    }
}
