import SwiftData
import SwiftUI

/// Earlier imports on the import page, each with 撤销 (asks first). The page
/// shows it only when there are some.
struct ImportBatchesSection: View {
    @Environment(\.modelContext) private var modelContext
    let batches: [LedgerCSVImportBatch]
    let reload: () -> Void
    @State private var confirming: LedgerCSVImportBatch?
    @State private var errorMessage: String?

    var body: some View {
        Section {
            ForEach(batches) { batch in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(batch.count) 条 · \(ImportView.range(batch.firstDate, batch.lastDate))")
                        Text("\(RawEntryHistoryPresentation.friendlyTimeText(batch.importedAt)) 导入")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("撤销", role: .destructive) { confirming = batch }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("importBatchUndo")
                }
            }
        } header: {
            Text("导入过的记录")
        } footer: {
            Text("撤销会删掉那一次导入的全部记录，其他记录和账户余额不变。").pageNote()
        }
        .alert("撤销这次导入？", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
               presenting: confirming) { batch in
            Button("删除 \(batch.count) 条记录", role: .destructive) { undo(batch) }
            Button("取消", role: .cancel) {}
        } message: { batch in
            Text(batch.editedCount > 0
                 ? "会删掉这次导入的 \(batch.count) 条记录，其中 \(batch.editedCount) 条导入后改过。删除后不能恢复。"
                 : "会删掉这次导入的 \(batch.count) 条记录。删除后不能恢复。")
        }
        .alert("没有撤销", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func undo(_ batch: LedgerCSVImportBatch) {
        do {
            try LedgerCSVImportBatches.undo(batch, in: modelContext.container)
        } catch {
            errorMessage = String(localized: "这次导入的记录没有删掉，请再试一次。")
        }
        reload()
    }
}
