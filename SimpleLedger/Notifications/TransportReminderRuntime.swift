import Foundation
import SwiftData

/// Connects the transport reminder to the running app: the real notification
/// center, the one data container and the daily 8:00 reminder.
@MainActor
enum TransportReminderRuntime {
    static func make() -> TransportReminder {
        #if DEBUG
        if let isolated = Stage310TransportTestSupport.reminder() { return isolated }
        #endif
        return TransportReminder(store: TransportReminderStore(), center: NativeTransportReminderCenter())
    }

    static var openContainer: ModelContainer? {
        if case .ready(let container) = StoreLoader.shared.state { return container }
        return nil
    }

    /// A reply can start the app in the background without any screen, so the
    /// store may have to be opened here; `StoreLoader` still opens it only once.
    /// Nothing is saved while a backup waits to replace the store or older data
    /// still needs the user or its upgrade.
    static func readyContainer() throws -> ModelContainer {
        let store = ModelConfiguration(schema: SchemaV3.schema, cloudKitDatabase: .none).url
        guard !StoreRestore.isPending(at: store) else { throw TransportFareError.notReady }
        StoreLoader.shared.load { try SimpleLedgerApp.openStore() }
        guard let container = openContainer, !OldRecordsClearing.isPending(container),
              (try? LegacyFinancialMigration().migrate(in: container)) != nil else { throw TransportFareError.notReady }
        return container
    }

    /// Finishes everything a reply needs before the system may suspend the app.
    static func respond(to reply: TransportReminderReply) async {
        let reminder = TransportReminder.shared
        await reminder.handle(reply, open: readyContainer)
        guard reply.action != .open, let container = try? readyContainer() else { return }
        await reminder.refresh(in: container)
        // Tomorrow's 8:00 text counts today's expenses.
        let daily = DailyNotificationRuntime.shared
        daily.contentProvider = { DailyNotificationContentBuilder.make(in: container, fireDates: $0) }
        await daily.refresh()
    }
}
