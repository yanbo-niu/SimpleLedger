import SwiftData
import SwiftUI

/// The additive data backfill finishes before any financial screen can report
/// balances. A failed save is recoverable; it never replaces or clears the store.
struct FinancialStartupView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var ready = false
    @State private var failed = false
    /// 3.0: the one-time old-records clearing waits for the user's choice.
    @State private var clearPending = false

    var body: some View {
        Group {
            if clearPending {
                ClearOldRecordsView {
                    clearPending = false
                    prepare()
                }
            } else if ready {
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
        .task {
            // 3.0: one screen refresh after the store opens, so the splash strokes
            // move before the data check and home screen are built.
            await FrameClock.nextFrames()
            prepare()
        }
    }

    private func prepare() {
        guard !ready else { return }
        if OldRecordsClearing.isPending(modelContext.container) {
            // Nothing else runs on the old records before the user decides.
            clearPending = true
            StartupProgress.shared.mark(.dataChecked)
            return
        }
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
