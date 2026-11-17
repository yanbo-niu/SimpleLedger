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
    @State private var resumePrompt = TranscriptionResumePrompt.shared
    @State private var startup = StartupProgress.shared

    init() {
        // 2.7: recreate the system background session before any of its events
        // can arrive, so results finished while the app was away are saved.
        #if DEBUG
        guard !Stage15TestIsolation.isUnitTestHost else { return }
        #endif
        let container = sharedModelContainer
        BackgroundTranscriptionSession.shared.activate { tag, result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    RawEntryTranscriber.completeDelivered(tag, result: result, in: container)
                }
            }
        }
    }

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
            AppRootView()
                .tint(.blue)
                .environment(notifications)
                .task {
                    BalanceSyncStore().refresh()
                    startup.mark(.balanceSynced)
                    let container = sharedModelContainer
                    notifications.contentProvider = { fireDate in
                        DailyNotificationContentBuilder.make(in: container, fireDate: fireDate)
                    }
                    await notifications.refresh()
                    startup.mark(.notificationsRefreshed)
                    await resumePrompt.check(in: container)
                    startup.mark(.transcriptionChecked)
                }
                // 2.8: the prompt waits until the user has left the splash screen.
                .alert("有 \(resumePrompt.pendingIDs.count) 条记录未完成转录", isPresented: Binding(
                    get: { startup.hasEntered && !resumePrompt.pendingIDs.isEmpty },
                    set: { if !$0 { resumePrompt.dismiss() } })) {
                    Button("继续转录") { resumePrompt.resume(in: sharedModelContainer) }
                    Button("稍后", role: .cancel) { resumePrompt.dismiss() }
                } message: {
                    Text("应用关闭时这些记录的转录尚未完成，原文已保留。是否继续转录？")
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        BalanceSyncStore().refresh()
                        let container = sharedModelContainer
                        Task { await resumePrompt.check(in: container) }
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
