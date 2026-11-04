import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct CSVExportView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var startDate = FinancialSummaryCalendar.interval(for: .month, containing: .now).start
    @State private var endDate = Date.now
    @State private var snapshot: LedgerCSVSnapshot?
    @State private var isExporting = false
    @State private var errorMessage: String?
    @State private var completionMessage: String?

    var body: some View {
        Form {
            Section {
                DatePicker("开始日期", selection: $startDate, displayedComponents: .date)
                    .accessibilityIdentifier("csvStartDate")
                DatePicker("结束日期", selection: $endDate, displayedComponents: .date)
                    .accessibilityIdentifier("csvEndDate")
            } footer: {
                Text("包含开始和结束日期当天，按新加坡时间（Asia/Singapore）导出。")
            }
            .disabled(isExporting)

            Section {
                Button("导出 CSV", action: export)
                    .disabled(isExporting)
                    .accessibilityIdentifier("csvExport")

                if let snapshot {
                    Text("本次文件：\(snapshot.transactionIDs.count) 笔正式交易")
                        .accessibilityIdentifier("csvExportCount")
                    if snapshot.transactionIDs.isEmpty {
                        Text("所选日期没有已批准的有效正式交易，文件仅包含列标题。")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("csvEmptyRange")
                    }
                    if !snapshot.excludedTransactionIDs.isEmpty {
                        Text("本期另有 \(snapshot.excludedTransactionIDs.count) 笔未确认或待复核账目未导出，请在账本核对。")
                            .foregroundStyle(.secondary)
                    }
                    if snapshot.protectedTextCellCount > 0 {
                        Text("已对 \(snapshot.protectedTextCellCount) 个文本单元格添加安全前缀。")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("csvProtectedTextCount")
                    }
                }

                if let completionMessage {
                    Text(completionMessage)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("csvExportResult")
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("csvExportError")
                }
            } footer: {
                Text("仅导出已批准的有效正式交易，未转录原文和待确认候选不计入。导出后账本和原文均保留。")
            }

            Section("文件说明") {
                Text("UTF-8 CSV 保留中文、个人收支正负金额及最多两个 SGD 账户的独立变化。金额以 SGD 数值输出。")
                Text("可能被表格识别为公式或数字的文本会添加“文本：”前缀；金额保持数值，原文字完整保留在前缀后。")
                Text("CSV 是账本明细，不是可完整恢复应用的备份。")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .navigationTitle("导出 CSV")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
        .environment(\.locale, Locale(identifier: "zh_Hans_SG"))
        .onChange(of: startDate) { _, _ in clearResult() }
        .onChange(of: endDate) { _, _ in clearResult() }
        .fileExporter(
            isPresented: $isExporting,
            document: snapshot.map { LedgerCSVDocument(data: $0.data) },
            contentTypes: [.commaSeparatedText],
            defaultFilename: snapshot?.filename,
            onCompletion: handleCompletion,
            onCancellation: {
                completionMessage = "已取消导出，账本和原文均保留。"
                errorMessage = nil
            }
        )
    }

    private func clearResult() {
        guard !isExporting else { return }
        snapshot = nil
        errorMessage = nil
        completionMessage = nil
    }

    private func export() {
        guard !isExporting else { return }
        clearResult()
        do {
            // A new committed snapshot is generated on every explicit request.
            // The native exporter receives these same bytes until it finishes.
            snapshot = try LedgerCSVExporter.generate(in: modelContext.container,
                startDate: startDate, endDate: endDate)
            isExporting = true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? "无法生成 CSV，请重试读取本机账本。"
        }
    }

    private func handleCompletion(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            completionMessage = "系统已完成导出，请到所选位置核对文件。账本和原文均保留。"
            errorMessage = nil
        case .failure(let error):
            let failure = error as NSError
            if failure.domain == NSCocoaErrorDomain && failure.code == NSUserCancelledError {
                completionMessage = "已取消导出，账本和原文均保留。"
                errorMessage = nil
            } else {
                completionMessage = nil
                errorMessage = "文件导出未完成，请重试并检查保存位置。账本和原文均保留。"
            }
        }
    }
}
