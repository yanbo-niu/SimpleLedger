import SwiftUI

/// Preserve the home shortcut while sharing the same ledger and editing flow.
struct SavedTransactionsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LedgerView(title: "已保存记录")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
        }
    }
}
