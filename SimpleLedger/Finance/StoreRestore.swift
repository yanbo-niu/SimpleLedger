import Foundation
import SwiftData

/// 3.6 恢复: the database cannot be swapped while the app is using it, so a
/// confirmed backup is first checked and put aside (`stage`), and takes the
/// store's place at the next launch, before anything opens it (`applyPending`):
/// 1. the current database is copied to `MigrationSnapshots/before-restore-…`;
/// 2. the backup is put in its place, opened, and compared with what was
///    checked before; any difference puts the copy back.
/// Being killed at any point is safe: the next launch starts step 1 or 2 again
/// with the same first copy.
@MainActor
enum StoreRestore {
    static let folderName = "PendingRestore"

    enum Outcome: Equatable {
        case restored
        /// The previous records are back, unchanged.
        case failed
    }

    /// Set by `applyPending` for the home screen to report once.
    static var lastOutcome: Outcome?

    struct Checked {
        let backup: StoreBackup
        let summary: StoreBackupSummary
    }

    /// Reads and fully checks a file the user picked. Changes nothing.
    static func check(_ file: Data) throws -> Checked {
        struct Header: Decodable { let format: String?, version: Int? }
        guard let header = try? JSONDecoder().decode(Header.self, from: file),
              header.format == StoreBackup.formatName, let version = header.version else {
            throw StoreBackupError.notABackup
        }
        guard version <= StoreBackup.currentVersion else { throw StoreBackupError.newerVersion }
        guard let backup = try? JSONDecoder().decode(StoreBackup.self, from: file),
              StoreBackup.digest(backup.store) == backup.storeSHA256 else { throw StoreBackupError.damaged }
        let folder = try StoreBackupMaker.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("check.store")
        try backup.store.write(to: url)
        let counts: [String: Int] = try autoreleasepool {
            do {
                return try StoreInventory.read(current: StoreUpgrader.openContainer(StoreBackupMaker.configuration(url)),
                                               includes30Columns: true).counts
            } catch StoreUpgradeError.unknownStoreVersion {
                throw StoreBackupError.newerVersion
            } catch {
                throw StoreBackupError.damaged
            }
        }
        return Checked(backup: backup, summary: StoreBackupSummary(
            createdAt: backup.createdAt, transactions: counts["LedgerTransaction"] ?? 0,
            notes: counts["RawEntry"] ?? 0, accounts: counts["SGDAccount"] ?? 0))
    }

    static func isPending(for container: ModelContainer) -> Bool {
        guard let store = storeURL(container) else { return false }
        return FileManager.default.fileExists(atPath: backupURL(store).path)
    }

    /// Puts a checked backup aside for the next launch.
    static func stage(_ checked: Checked, for container: ModelContainer) throws {
        guard let store = storeURL(container) else { throw StoreBackupError.notOnDisk }
        cancel(for: container)
        try FileManager.default.createDirectory(at: folder(store), withIntermediateDirectories: true)
        // Last and atomic: a half-written backup is never picked up.
        try JSONEncoder().encode(checked.backup).write(to: backupURL(store), options: .atomic)
    }

    static func cancel(for container: ModelContainer) {
        if let store = storeURL(container) { try? FileManager.default.removeItem(at: folder(store)) }
    }

    /// Called at launch before the store is opened. Never throws: whatever
    /// happens, the store is left as either the backup or the previous records.
    static func applyPending(to store: URL, summariesURL: URL? = nil,
                             tamper: ((inout StoreInventory) -> Void)? = nil) {
        guard let file = try? Data(contentsOf: backupURL(store)) else { return }
        defer { finish(store) }
        guard let checked = try? check(file) else { lastOutcome = .failed; return }
        let backup = checked.backup
        var saved: StoreSnapshot?
        var touched = false
        do {
            saved = try previousStore(store)
            touched = true
            try replace(store, with: backup.store)
            var now = try inventory(store)
            tamper?(&now)
            guard try now == inventoryOfCopy(backup.store) else { throw StoreUpgradeError.verificationFailed }
        } catch {
            if let saved {
                try? saved.restore(to: store)
            } else if touched {
                // There was no database before: leave none, not a doubtful one.
                for (_, url) in StoreSnapshot.files(of: store) { try? FileManager.default.removeItem(at: url) }
            }
            lastOutcome = .failed
            return
        }
        restoreSettings(backup, summariesURL: summariesURL ?? CandidateSummaryStore.shared.url)
        lastOutcome = .restored
    }

    // MARK: Steps

    /// A backup must never be applied twice: later records would be lost. If it
    /// cannot be deleted it is emptied, and an empty one changes nothing.
    private static func finish(_ store: URL) {
        try? FileManager.default.removeItem(at: folder(store))
        if FileManager.default.fileExists(atPath: backupURL(store).path) {
            try? Data().write(to: backupURL(store))
        }
    }

    /// The copy of the records being replaced. After an interrupted attempt the
    /// store may already be half replaced, so the first copy is used again.
    private static func previousStore(_ store: URL) throws -> StoreSnapshot? {
        let note = folder(store).appendingPathComponent("previous.txt")
        let root = store.deletingLastPathComponent().appendingPathComponent(StoreSnapshot.folderName, isDirectory: true)
        if let name = try? String(contentsOf: note, encoding: .utf8) {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            let suffixes = StoreSnapshot.companionSuffixes.filter {
                FileManager.default.fileExists(atPath: folder.appendingPathComponent(store.lastPathComponent + $0).path)
            }
            guard suffixes.contains("") else { throw StoreBackupError.copyFailed }
            return StoreSnapshot(folder: folder, copiedSuffixes: suffixes)
        }
        // A new phone may have no database yet: nothing to keep.
        guard FileManager.default.fileExists(atPath: store.path) else { return nil }
        let snapshot = try StoreSnapshot.take(of: store, label: "before-restore")
        try Data(snapshot.folder.lastPathComponent.utf8).write(to: note, options: .atomic)
        return snapshot
    }

    private static func replace(_ store: URL, with data: Data) throws {
        let incoming = folder(store).appendingPathComponent("incoming.store")
        try data.write(to: incoming, options: .atomic)
        for (_, url) in StoreSnapshot.files(of: store) where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try FileManager.default.createDirectory(at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: incoming, to: store)
    }

    private static func inventory(_ url: URL) throws -> StoreInventory {
        try autoreleasepool {
            try StoreInventory.read(current: StoreUpgrader.openContainer(StoreBackupMaker.configuration(url)),
                                    includes30Columns: true)
        }
    }

    private static func inventoryOfCopy(_ data: Data) throws -> StoreInventory {
        let folder = try StoreBackupMaker.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("expected.store")
        try data.write(to: url)
        return try inventory(url)
    }

    /// Small things outside the database. Losing one never affects a record.
    private static func restoreSettings(_ backup: StoreBackup, summariesURL: URL) {
        if let summaries = backup.summaries {
            try? FileManager.default.createDirectory(at: summariesURL.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? summaries.write(to: summariesURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        if let location = backup.location, LocationTable.location(location) != nil { LocationSettings().current = location }
        if let remembers = backup.remembersPaymentHabits { PaymentHabitSettings.live().isEnabled = remembers }
        if let sync = backup.lastBalanceSync { BalanceSyncStore().syncNow(sync) }
    }

    private static func folder(_ store: URL) -> URL {
        store.deletingLastPathComponent().appendingPathComponent(folderName, isDirectory: true)
    }

    private static func backupURL(_ store: URL) -> URL { folder(store).appendingPathComponent("backup.json") }

    private static func storeURL(_ container: ModelContainer) -> URL? {
        container.configurations.first { !$0.isStoredInMemoryOnly }?.url
    }
}
