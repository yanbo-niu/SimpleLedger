//
//  ContentView.swift
//  SimpleLedger
//
//  Created by Niu Yanbo on 1/11/26.
//

import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var dailyRoute = DailyNotificationRoute.shared
    @State private var transport = TransportReminder.shared
    @State private var otherAI = OtherAITranscription.shared
    @State private var path: [AppDestination] = []
    /// Beta 版's open entry. It and `path` follow each other on 设置, so
    /// switching the interface there stays on the settings page.
    @State private var tab = ChatTab.record
    @State private var interface = InterfaceSettings.shared
    @State private var restoreOutcome: StoreRestore.Outcome?

    var body: some View {
        root
        // 3.1「其他 AI」：回到前台时看一次剪贴板；加入了记录就打开历史记录 › 待确认。
        // Beta 版不自动读，用聊天里的「粘贴」。
        .onAppear { checkClipboard() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { checkClipboard() }
        }
        .onChange(of: otherAI.opensReview) { _, opens in
            if interface.style == .classic, opens, path.last != .history { path = [.history] }
        }
        .overlay(alignment: .bottom) {
            // The History page shows the result in its own bottom bar.
            if !otherAI.historyIsVisible, let toast = otherAI.toast {
                OtherAIToastView(toast: toast) { otherAI.toast = nil }
                    .padding(.horizontal, 16)
                    // Beta 版 keeps its input and entries at the bottom.
                    .padding(.bottom, interface.style == .beta ? 140 : 24)
            }
        }
        .alert("有几行没能加入", isPresented: Binding(get: { otherAI.problemReport != nil },
                                              set: { if !$0 { otherAI.problemReport = nil } })) {
            Button("好", role: .cancel) { otherAI.problemReport = nil }
        } message: { Text(otherAI.problemReport ?? "") }
        // 3.6: once after a restore, whatever its result.
        .onAppear {
            restoreOutcome = StoreRestore.lastOutcome
            StoreRestore.lastOutcome = nil
        }
        .alert(restoreOutcome == .restored ? "已恢复备份" : "没有恢复",
               isPresented: Binding(get: { restoreOutcome != nil }, set: { if !$0 { restoreOutcome = nil } })) {
            Button("好", role: .cancel) { restoreOutcome = nil }
        } message: {
            Text(restoreOutcome == .restored ? "现在的记录和备份里的一样。" : "备份没有用上，原来的记录都还在。")
        }
        .sheet(isPresented: $dailyRoute.showsReport) {
            NavigationStack {
                DailySpendingReportView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { dailyRoute.showsReport = false }
                        }
                    }
            }
        }
        // 3.10: a tapped transport reminder or the home card opens that day's fare.
        // Beta 版 asks in the chat (`BetaRootView`).
        .sheet(item: Binding(get: { interface.style == .classic ? transport.entry : nil },
                             set: { transport.entry = $0 })) { entry in
            TransportFareEntryView(entry: entry, reminder: transport, container: modelContext.container)
        }
        #if DEBUG
        .task {
            if Stage28NotificationTestSupport.opensReport { dailyRoute.showsReport = true }
        }
        #endif
    }

    private func checkClipboard() {
        if interface.style == .classic { otherAI.checkClipboard(in: modelContext.container) }
    }

    @ViewBuilder
    private var root: some View {
        switch interface.style {
        case .classic:
            classicRoot
                .onChange(of: path) { _, path in tab = path.last == .settings ? .settings : .record }
        case .beta:
            BetaRootView(tab: $tab)
                .onChange(of: tab) { _, tab in path = tab == .settings ? [.settings] : [] }
        }
    }

    private var classicRoot: some View {
        NavigationStack(path: $path) {
            HomeView()
                .navigationTitle("简记")
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        ForEach(AppDestination.toolbarItems) { destination in
                            NavigationLink(value: destination) {
                                Label(destination.title, systemImage: destination.systemImage)
                                    .labelStyle(.iconOnly)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .tint(.primary)
                            .accessibilityLabel(destination.title)
                            .accessibilityIdentifier("toolbar-\(destination)")
                        }
                    }
                }
                .navigationDestination(for: AppDestination.self) { destination in
                    switch destination {
                    case .history:
                        RawEntryHistoryView()
                    case .ledger:
                        LedgerView()
                    case .yesterdayLedger:
                        LedgerView(initialRange: .yesterday)
                    case .accounts:
                        AccountsView()
                    case .settings:
                        SettingsView()
                    }
                }
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                              PendingCandidateGroup.self, PendingTransactionCandidate.self], inMemory: true)
}
