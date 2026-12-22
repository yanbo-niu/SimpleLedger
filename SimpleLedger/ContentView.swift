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
    @State private var otherAI = OtherAITranscription.shared
    @State private var path: [AppDestination] = []
    var body: some View {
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
        // 3.1「其他 AI」：回到前台时看一次剪贴板；加入了记录就打开历史记录 › 待确认。
        .onAppear { otherAI.checkClipboard(in: modelContext.container) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { otherAI.checkClipboard(in: modelContext.container) }
        }
        .onChange(of: otherAI.opensReview) { _, opens in
            if opens, path.last != .history { path = [.history] }
        }
        .overlay(alignment: .bottom) {
            // The History page shows the result in its own bottom bar.
            if !otherAI.historyIsVisible, let toast = otherAI.toast {
                OtherAIToastView(toast: toast) { otherAI.toast = nil }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
            }
        }
        .alert("有几行没能加入", isPresented: Binding(get: { otherAI.problemReport != nil },
                                              set: { if !$0 { otherAI.problemReport = nil } })) {
            Button("好", role: .cancel) { otherAI.problemReport = nil }
        } message: { Text(otherAI.problemReport ?? "") }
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
        #if DEBUG
        .task {
            if Stage28NotificationTestSupport.opensReport { dailyRoute.showsReport = true }
        }
        #endif
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                              PendingCandidateGroup.self, PendingTransactionCandidate.self], inMemory: true)
}
