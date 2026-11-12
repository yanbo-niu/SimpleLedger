//
//  SimpleLedgerApp.swift
//  SimpleLedger
//
//  Created by Niu Yanbo on 1/11/26.
//

import Foundation
import SwiftUI
import SwiftData

@main
struct SimpleLedgerApp: App {
    @UIApplicationDelegateAdaptor(DailyNotificationAppDelegate.self) private var notificationDelegate
    @State private var notifications = DailyNotificationRuntime.makeScheduler()
    @Environment(\.scenePhase) private var scenePhase
    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Item.self,
            LedgerTransaction.self,
            RawEntry.self,
            SGDAccount.self,
            PendingCandidateGroup.self,
            PendingTransactionCandidate.self,
        ])
        // Empty-state UI verification uses the same schema without touching the
        // user's on-disk store. This launch option is absent from release builds.
        #if DEBUG
        let isUnitTestHost = Stage15TestIsolation.isUnitTestHost
        Stage15TestIsolation.detectedAtContainerCreation = isUnitTestHost
        let usesMemoryStore = ProcessInfo.processInfo.arguments.contains("-stage07-empty-ledger-test")
            || Stage11UITestSupport.isEnabled
            || isUnitTestHost
        #else
        let usesMemoryStore = false
        #endif
        let modelConfiguration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: usesMemoryStore,
            cloudKitDatabase: .none
        )

        do {
            #if DEBUG
            let configuration = try Stage14UITestSupport.configuration(for: schema) ?? modelConfiguration
            #else
            let configuration = modelConfiguration
            #endif
            let container = try ModelContainer(for: schema, configurations: [configuration])
            #if DEBUG
            if Stage11UITestSupport.isEnabled {
                try Stage11UITestSupport.seed(in: container)
            }
            try Stage28NotificationTestSupport.seed(in: container)
            #endif
            return container
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            FinancialStartupView()
                .tint(.blue)
                .environment(notifications)
                .task {
                    BalanceSyncStore().refresh()
                    let container = sharedModelContainer
                    notifications.contentProvider = { fireDate in
                        DailyNotificationContentBuilder.make(in: container, fireDate: fireDate)
                    }
                    await notifications.refresh()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        BalanceSyncStore().refresh()
                        Task { await notifications.refresh() }
                    } else if phase == .background {
                        // Rebuild pending texts with the latest records before suspension.
                        let task = UIApplication.shared.beginBackgroundTask(expirationHandler: nil)
                        Task {
                            await notifications.refresh()
                            UIApplication.shared.endBackgroundTask(task)
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                    Task { await notifications.refresh() }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    Task { await notifications.refresh() }
                }
        }
        .modelContainer(sharedModelContainer)
    }
}
