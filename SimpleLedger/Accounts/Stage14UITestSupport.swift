#if DEBUG
import Foundation
import SwiftData

/// A unique, explicitly requested UI-test store survives process relaunch.
/// No fixture data is seeded and the user's normal store is never touched.
enum Stage14UITestSupport {
    static func configuration(for schema: Schema) throws -> ModelConfiguration? {
        guard ProcessInfo.processInfo.arguments.contains("-stage14-account-test"),
              let value = ProcessInfo.processInfo.environment["STAGE14_STORE_ID"],
              let id = UUID(uuidString: value) else { return nil }
        let directory = URL.applicationSupportDirectory
            .appendingPathComponent("Stage14UITests", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return ModelConfiguration(schema: schema,
                                  url: directory.appendingPathComponent("accounts.store"),
                                  cloudKitDatabase: .none)
    }
}
#endif
