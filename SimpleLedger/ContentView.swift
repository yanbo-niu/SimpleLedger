//
//  ContentView.swift
//  SimpleLedger
//
//  Created by Niu Yanbo on 1/11/26.
//

import SwiftData
import SwiftUI

struct ContentView: View {
    @State private var dailyRoute = DailyNotificationRoute.shared
    var body: some View {
        NavigationStack {
            HomeView()
                .navigationTitle("简记")
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        ForEach(AppDestination.toolbarItems) { destination in
                            NavigationLink(value: destination) {
                                Label(destination.rawValue, systemImage: destination.systemImage)
                                    .labelStyle(.iconOnly)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .tint(.primary)
                            .accessibilityLabel(destination.rawValue)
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
                        OpenAISettingsView()
                    }
                }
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
