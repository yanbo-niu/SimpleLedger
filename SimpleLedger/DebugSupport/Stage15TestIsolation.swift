import Foundation

#if DEBUG
enum Stage15TestIsolation {
    // Captured before opening the app container, so tests can verify detection
    // happened at startup rather than only after XCTest finished loading.
    static var detectedAtContainerCreation = false

    /// XCTest loads into the app before its SwiftUI App initializer. Both checks
    /// are debug-only; UI tests use their explicit UUID disk-store configuration.
    static var isUnitTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    /// Unit tests or any UI-test launch flag ("-stage…"). Such runs use their
    /// own UserDefaults suites and never touch the user's real preferences.
    static var isTestLaunch: Bool {
        isUnitTestHost || ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-stage") })
    }
}
#endif
