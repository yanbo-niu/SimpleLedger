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
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var notifications = DailyNotificationRuntime.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var resumePrompt = TranscriptionResumePrompt.shared
    @State private var startup = StartupProgress.shared

    init() {
        // 2.7: recreate the system background session before any of its events
        // can arrive, so results finished while the app was away are saved.
        // 3.0: a result that arrives before the store is open waits for it.
        #if DEBUG
        guard !Stage15TestIsolation.isUnitTestHost else {
            // Unit tests never show the splash; open the in-memory store at once.
            StoreLoader.shared.load { try Self.openStore() }
            return
        }
        #endif
        BackgroundTranscriptionSession.shared.activate { tag, result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    StoreLoader.shared.whenReady { container in
                        RawEntryTranscriber.completeDelivered(tag, result: result, in: container)
                    }
                }
            }
        }
    }

    /// 3.0: called by AppRootView after the splash's first frame is on screen.
    /// A failure (2.10) shows StoreUnavailableView instead of crashing; nothing
    /// is deleted or reset.
    static func openStore() throws -> ModelContainer {
        // 3.0: versioned schema; a 2.x store is upgraded by StoreUpgrader.
        let schema = SchemaV3.schema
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

        #if DEBUG
        struct InjectedStoreFailure: Error {}
        if ProcessInfo.processInfo.arguments.contains("-stage210-store-unavailable-test") {
            throw InjectedStoreFailure()
        }
        let configuration = try Stage14UITestSupport.configuration(for: schema) ?? modelConfiguration
        #else
        let configuration = modelConfiguration
        #endif
        // 3.6: a confirmed backup takes the store's place before it is opened.
        if !configuration.isStoredInMemoryOnly { try StoreRestore.applyPending(to: configuration.url) }
        let container = try StoreUpgrader.openContainer(configuration)
        #if DEBUG
        if Stage11UITestSupport.isEnabled {
            try Stage11UITestSupport.seed(in: container)
        }
        try Stage28NotificationTestSupport.seed(in: container)
        try Stage30ClearTestSupport.seed(in: container)
        try Stage31LocalizationTestSupport.seed(in: container)
        try Stage310TransportTestSupport.seed(in: container)
        try DemoRecordingSupport.seed(in: container)
        try StageChatTestSupport.seed(in: container)
        #endif
        return container
    }

    var body: some Scene {
        WindowGroup {
            AppRootView(open: { try Self.openStore() }) { container in app(container) }
        }
    }

    /// Everything under the splash once the store is open.
    private func app(_ container: ModelContainer) -> some View {
        FinancialStartupView()
            .tint(.blue)
            .environment(notifications)
            .task {
                BalanceSyncStore().refresh()
                startup.mark(.balanceSynced)
                notifications.contentProvider = { DailyNotificationContentBuilder.make(in: container, fireDates: $0) }
                // 3.0: one screen refresh between launch steps keeps the strokes moving.
                await FrameClock.nextFrames()
                await notifications.refresh()
                await TransportReminder.shared.refresh(in: container)
                startup.mark(.notificationsRefreshed)
                await FrameClock.nextFrames()
                await resumePrompt.check(in: container)
                startup.mark(.transcriptionChecked)
            }
            // 2.8: the prompt waits until the user has left the splash screen.
            // 3.0 (2026-11-30): it also waits for every launch step, so it is not
            // shown over "正在检查本机数据…" and torn down when the home screen
            // replaces it; only the two buttons count as the user's answer.
            .alert("有 \(resumePrompt.pendingIDs.count) 条记录未完成转录", isPresented: Binding(
                get: { startup.hasEntered && startup.isComplete && !resumePrompt.pendingIDs.isEmpty },
                set: { _ in })) {
                Button("继续转录") { resumePrompt.resume(in: container) }
                Button("稍后", role: .cancel) { resumePrompt.dismiss() }
            } message: {
                Text("应用关闭时这些记录的转录尚未完成，原文已保留。是否继续转录？")
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    BalanceSyncStore().refresh()
                    Task { await resumePrompt.check(in: container) }
                    refreshNotifications(container)
                } else if phase == .background {
                    // Rebuild pending texts with the latest records before suspension.
                    // End the grace time exactly once, also when iOS reclaims it
                    // early; an unended task gets the app terminated (2.10).
                    let grace = BackgroundGrace()
                    grace.begin()
                    Task {
                        await notifications.refresh()
                        await TransportReminder.shared.refresh(in: container)
                        grace.end()
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                refreshNotifications(container)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                refreshNotifications(container)
            }
            // 3.10: any saved change may record, delete or move a transport fare.
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
                Task { await TransportReminder.shared.refresh(in: container) }
            }
            .modelContainer(container)
    }

    private func refreshNotifications(_ container: ModelContainer) {
        Task {
            await notifications.refresh()
            await TransportReminder.shared.refresh(in: container)
        }
    }
}

/// A one-shot UIKit background-task grace period.
@MainActor
private final class BackgroundGrace {
    private var task: UIBackgroundTaskIdentifier = .invalid

    func begin() {
        task = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}

/// Shown when SwiftData cannot open the on-disk store. The store file is left
/// untouched; no recovery, reset or migration is attempted from here.
struct StoreUnavailableView: View {
    /// 3.0: the upgrade check found a difference and put the old data back.
    var upgradeFailed = false

    var body: some View {
        ContentUnavailableView {
            Label(upgradeFailed ? "数据升级没有完成" : "无法打开本机数据", systemImage: "exclamationmark.triangle")
        } description: {
            if upgradeFailed {
                Text("升级到 3.0 时核对没有通过，原来的数据已经保留，没有任何改动。请先不要删除 App，联系开发者处理；也可以装回 2.12 继续使用。")
            } else {
                Text("记账数据未被删除，但这次无法读取。请完全关闭 App 后重新打开；如仍无法打开，请检查 iPhone 剩余存储空间，或重启 iPhone 后再试。")
            }
        }
        .accessibilityIdentifier("storeUnavailable")
    }
}
