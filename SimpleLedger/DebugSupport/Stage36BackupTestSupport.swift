#if DEBUG
import Foundation

/// UI tests of 3.6 backup and restore cannot drive the system file picker.
/// With `-stage36-backup-test`, 备份 writes to and 恢复 reads from one file in
/// the test's own temporary folder. Test launches only.
enum Stage36BackupTestSupport {
    static var file: URL? {
        let process = ProcessInfo.processInfo
        guard process.arguments.contains("-stage36-backup-test"),
              let value = process.environment["STAGE14_STORE_ID"], let id = UUID(uuidString: value) else { return nil }
        return FileManager.default.temporaryDirectory.appendingPathComponent("Stage36-\(id.uuidString).json")
    }
}
#endif
