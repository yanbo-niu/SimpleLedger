import SwiftData
import SwiftUI

/// 导入 in Beta 版 (screen 67); reading, checking and writing stay in `ImportView`.
extension ImportView {
    var betaChooseSection: some View {
        Section {
            betaSource(title: "从文件导入", subtitle: "选择 CSV 文件", action: chooseFile)
                .accessibilityIdentifier("importChooseFile")
            betaSource(title: "从剪贴板粘贴", subtitle: "粘贴 AI 生成的 CSV") {
                OtherAITranscription.shared.pasteNow(in: modelContext.container)
            }
            .accessibilityIdentifier("importPasteClipboard")
        } footer: {
            Text("从文件导入：只认简记导出的格式，导入的只作历史。从剪贴板粘贴：读其他 AI 给的结果，在聊天里同意后才入账。").pageNote()
        }
    }

    private func betaSource(title: LocalizedStringKey, subtitle: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(ChatStyle.text)
                    Text(subtitle).chatFont(15).foregroundStyle(ChatStyle.note)
                }
                Spacer(minLength: 0)
                BetaDisclosure()
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Screen 67.
    @ViewBuilder
    func betaReadySections(name: String, data: Data, preview: LedgerCSVImportPreview) -> some View {
        Section {
            LabeledContent("文件", value: name).accessibilityIdentifier("importFile")
            LabeledContent("日期", value: preview.rowCount == 0
                           ? String(localized: "没有新的记录") : Self.range(preview.firstDate, preview.lastDate))
                .accessibilityIdentifier("importDateRange")
        }
        Section {
            BetaCount(number: String(preview.rowCount), words: String(localized: "笔可以导入"))
                .accessibilityIdentifier("importRowCount")
            if preview.duplicateCount > 0 {
                Toggle(isOn: Binding(get: { skipsDuplicates }, set: { skipsDuplicates = $0; refreshPreview(data) })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("跳过账本里已有的")
                        Text("有 \(preview.duplicateCount) 笔和账本里的日期、类型、内容和金额都一样").chatFont(15).foregroundStyle(ChatStyle.note)
                    }
                }
                .accessibilityIdentifier("importSkipDuplicates")
            }
            ForEach(preview.expenses, id: \.currency) { betaTotalRow($0.currency, $0.cents, income: false) }
            ForEach(preview.incomes, id: \.currency) { betaTotalRow($0.currency, $0.cents, income: true) }
        }
        Section {
            BetaMainButton(title: String(localized: "导入 \(preview.rowCount) 笔")) { commit(data, count: preview.rowCount) }
                .disabled(preview.rowCount == 0)
                .accessibilityIdentifier("importConfirm")
            Text("导入的只作历史，不改账户余额。导错了可以整批撤销。").pageNote().listRowSeparator(.hidden)
            Button("换一个文件", action: chooseFile)
                .foregroundStyle(ChatStyle.link)
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("importChangeFile")
        }
    }

    private func betaTotalRow(_ currency: String, _ cents: Int64, income: Bool) -> some View {
        LabeledContent(income ? "收入" : "支出") {
            Text(verbatim: Money.display(cents, currency: currency)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("import\(income ? "Income" : "Expense")-\(currency)")
    }
}
