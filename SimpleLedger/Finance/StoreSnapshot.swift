import Foundation

/// A byte-for-byte copy of the on-disk store files (the database and its
/// "-wal"/"-shm" companions), taken while no container has the store open.
/// 3.0: kept in `Application Support/MigrationSnapshots/` next to the store
/// and never deleted by the app.
struct StoreSnapshot {
    static let folderName = "MigrationSnapshots"
    static let companionSuffixes = ["", "-wal", "-shm"]

    let folder: URL
    /// Suffixes ("", "-wal", "-shm") that existed and were copied.
    let copiedSuffixes: [String]

    enum SnapshotError: Error { case copyMismatch, missingStore }

    static func files(of store: URL) -> [(suffix: String, url: URL)] {
        companionSuffixes.map { ($0, URL(fileURLWithPath: store.path + $0)) }
    }

    /// Copies the store into a new folder named by `label` and checks that
    /// every copy has the original's size. Throws (and leaves the store
    /// untouched) if anything cannot be copied.
    static func take(of store: URL, label: String, now: Date = .now) throws -> StoreSnapshot {
        let manager = FileManager.default
        guard manager.fileExists(atPath: store.path) else { throw SnapshotError.missingStore }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Singapore")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let root = store.deletingLastPathComponent().appendingPathComponent(folderName, isDirectory: true)
        var folder = root.appendingPathComponent("\(label)-\(formatter.string(from: now))", isDirectory: true)
        var attempt = 1
        while manager.fileExists(atPath: folder.path) {
            attempt += 1
            folder = root.appendingPathComponent("\(label)-\(formatter.string(from: now))-\(attempt)", isDirectory: true)
        }
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var copied: [String] = []
        for (suffix, source) in files(of: store) where manager.fileExists(atPath: source.path) {
            let target = folder.appendingPathComponent(source.lastPathComponent)
            try manager.copyItem(at: source, to: target)
            guard try size(source) == size(target) else { throw SnapshotError.copyMismatch }
            copied.append(suffix)
        }
        return StoreSnapshot(folder: folder, copiedSuffixes: copied)
    }

    /// Puts the copied files back in place of the store's current files.
    /// Call only after every container using the store has been released.
    func restore(to store: URL) throws {
        let manager = FileManager.default
        for (_, url) in Self.files(of: store) where manager.fileExists(atPath: url.path) {
            try manager.removeItem(at: url)
        }
        for (suffix, target) in Self.files(of: store) where copiedSuffixes.contains(suffix) {
            try manager.copyItem(at: folder.appendingPathComponent(target.lastPathComponent), to: target)
        }
    }

    private static func size(_ url: URL) throws -> Int64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.int64Value ?? -1
    }
}
