import CryptoKit
import Foundation
import SQLite3
import SwiftData

/// 3.6 完整备份 (用户批准 2026-12-22): one file with the whole database, for
/// changing phones or undoing a mistake. The database travels as it is, so a
/// backup made now can be upgraded by a later version like any older store.
/// API keys are never in it (they live in the Keychain and are not read here).
nonisolated struct StoreBackup: Codable {
    static let formatName = "SimpleLedgerBackup"
    static let currentVersion = 1

    var format = Self.formatName
    var version = Self.currentVersion
    let createdAt: Date
    let appVersion: String
    /// The SQLite file, and its SHA-256 to notice a damaged file.
    let store: Data
    let storeSHA256: String
    /// "AI 理解" texts of pending candidates (`CandidateSummaries/summaries.json`).
    var summaries: Data?
    /// The talk of the chat page (`Chat/chat.json`), Beta 版.
    var chat: Data?
    var location: String?
    var remembersPaymentHabits: Bool?
    var lastBalanceSync: Date?

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

enum StoreBackupError: LocalizedError, Equatable {
    case notOnDisk, copyFailed, busy
    case notABackup, damaged, newerVersion

    var errorDescription: String? {
        switch self {
        case .notOnDisk, .copyFailed: String(localized: "备份没有做成，记录没有变化。请再试一次。")
        case .busy: String(localized: "正在 AI 转录，请等转录结束后再试。")
        case .notABackup: String(localized: "这不是简记的备份文件。")
        case .damaged: String(localized: "备份文件不完整或已损坏，不能用来恢复。")
        case .newerVersion: String(localized: "这个备份来自更新版本的简记，请先更新 App。")
        }
    }
}

/// What a backup holds, counted from the database inside it.
struct StoreBackupSummary: Equatable {
    let createdAt: Date
    let transactions: Int
    let notes: Int
    let accounts: Int
}

@MainActor
enum StoreBackupMaker {
    static func fileName(at date: Date = .now) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd_HHmm"
        let stamp = formatter.string(from: LedgerClock.wall(date))
        return AppText.isChinese ? "简记备份_\(stamp).json" : "SimpleLedger_backup_\(stamp).json"
    }

    /// The file's bytes. The copy is opened and compared with the live
    /// database, value by value, before it is handed out.
    static func make(from container: ModelContainer, summariesURL: URL? = nil,
                     now: Date = .now) throws -> Data {
        guard let store = container.configurations.first(where: { !$0.isStoredInMemoryOnly })?.url else {
            throw StoreBackupError.notOnDisk
        }
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent("backup.store")
        try SQLiteCopy.copy(store, to: copy)
        let data = try Data(contentsOf: copy)
        let same = try autoreleasepool {
            try StoreInventory.read(current: StoreUpgrader.openContainer(configuration(copy)), includes30Columns: true)
                == StoreInventory.read(current: container, includes30Columns: true)
        }
        guard same else { throw StoreBackupError.copyFailed }
        let backup = StoreBackup(
            createdAt: now,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            store: data, storeSHA256: StoreBackup.digest(data),
            summaries: try? Data(contentsOf: summariesURL ?? CandidateSummaryStore.shared.url),
            chat: try? Data(contentsOf: ChatTalkStore.url(beside: store)),
            location: LocationSettings().current,
            remembersPaymentHabits: PaymentHabitSettings.live().isEnabled,
            lastBalanceSync: BalanceSyncStore().lastSync)
        return try JSONEncoder().encode(backup)
    }

    static func configuration(_ url: URL) -> ModelConfiguration {
        ModelConfiguration(schema: SchemaV3.schema, url: url, cloudKitDatabase: .none)
    }

    static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("StoreBackup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

/// SQLite's own online copy: consistent while the app has the store open, and
/// everything ends up in one file (no "-wal" beside it).
nonisolated enum SQLiteCopy {
    static func copy(_ source: URL, to target: URL) throws {
        var from: OpaquePointer?, to: OpaquePointer?
        defer { sqlite3_close(from); sqlite3_close(to) }
        guard sqlite3_open_v2(source.path, &from, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_open_v2(target.path, &to, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            throw StoreBackupError.copyFailed
        }
        sqlite3_busy_timeout(from, 3000)
        guard let job = sqlite3_backup_init(to, "main", from, "main") else { throw StoreBackupError.copyFailed }
        let step = sqlite3_backup_step(job, -1)
        guard sqlite3_backup_finish(job) == SQLITE_OK, step == SQLITE_DONE,
              sqlite3_exec(to, "PRAGMA journal_mode=DELETE", nil, nil, nil) == SQLITE_OK else {
            throw StoreBackupError.copyFailed
        }
    }
}
