import SwiftData
import SwiftUI

/// The additive data backfill finishes before any financial screen can report
/// balances. A failed save is recoverable; it never replaces or clears the store.
struct FinancialStartupView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var ready = false
    @State private var failed = false

    var body: some View {
        Group {
            if ready {
                ContentView()
            } else if failed {
                ContentUnavailableView {
                    Label("数据升级未完成", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("现有数据已保留，暂不显示账户余额，请重试。")
                } actions: {
                    Button("重试", action: prepare)
                }
            } else {
                ProgressView("正在检查本机数据…")
            }
        }
        .task { prepare() }
    }

    private func prepare() {
        guard !ready else { return }
        do {
            try LegacyFinancialMigration().migrate(in: modelContext.container)
            ready = true
            failed = false
            StartupProgress.shared.mark(.dataChecked)
        } catch {
            failed = true
            StartupProgress.shared.markFailed()
        }
    }
}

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
}
#endif
