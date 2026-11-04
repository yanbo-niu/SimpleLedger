import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct CSVExportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var startDate = FinancialSummaryCalendar.interval(for: .month, containing: .now).start
    @State private var endDate = Date.now
    @State private var snapshot: LedgerCSVSnapshot?
    @State private var isExporting = false
    @State private var errorMessage: String?
    @State private var completionMessage: String?
    @State private var deletionSession: ExportDeletionSession?
    @State private var showDeletionConfirmation = false
    @State private var deletionMessage: String?

    var body: some View {
        let currentSession = deletionSession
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
                if let deletionMessage {
                    Text(deletionMessage)
                        .accessibilityIdentifier("csvDeletionResult")
                }
            } footer: {
                Text("仅导出已批准的有效正式交易，未转录原文和待确认候选不计入。导出后默认保留全部数据。")
            }

            if let session = deletionSession,
               session.phase == .exported || session.phase == .confirming,
               !session.snapshot.transactionIDs.isEmpty {
                Section {
                    Text("本次选中：\(session.snapshot.transactionIDs.count) 笔已导出交易")
                        .accessibilityIdentifier("csvDeletionCount")
                    Toggle("我已到保存位置核对，确认 CSV 文件已实际保存", isOn: Binding(
                        get: { session.fileSavedConfirmed },
                        set: { session.setFileSavedConfirmed($0) }
                    ))
                    .accessibilityIdentifier("csvFileSavedConfirmation")
                    Button("保留全部交易") {
                        session.cancel()
                        deletionMessage = "已保留全部交易。"
                    }
                    .accessibilityIdentifier("csvKeepTransactions")
                    Button("删除本次已导出交易", role: .destructive, action: prepareDeletion)
                        .disabled(!session.fileSavedConfirmed || session.phase != .exported)
                        .accessibilityIdentifier("csvDeleteExported")
                } header: {
                    Text("可选：删除已导出交易")
                } footer: {
                    Text("系统完成导出不代表文件已永久保存。默认保留；如需删除，请先自行检查文件，下一步还需确认删除笔数。仅处理本次文件中的交易，不删除原文或候选。")
                }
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
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                showDeletionConfirmation = false
                deletionSession?.cancelConfirmation()
                if phase == .background, deletionSession?.phase == .exporting {
                    deletionSession?.cancel()
                }
            }
        }
        .onDisappear {
            showDeletionConfirmation = false
            deletionSession?.cancel()
        }
        .alert("删除本次导出的 \(deletionSession?.confirmation?.count ?? 0) 笔交易？",
               isPresented: $showDeletionConfirmation) {
            if let session = deletionSession, let request = session.confirmation {
                Button("保留全部", role: .cancel) { session.cancelConfirmation() }
                    .accessibilityIdentifier("csvCancelDeletion")
                Button("确认删除 \(request.count) 笔", role: .destructive) {
                    delete(session: session, confirmationID: request.id)
                }
                .accessibilityIdentifier("csvConfirmDeletion")
            }
        } message: {
            Text("将永久删除 \(deletionSession?.confirmation?.count ?? 0) 笔本次已导出交易，无法撤销。另有 \(deletionSession?.confirmation?.missingCount ?? 0) 笔已不存在，无需删除。原文、候选、处理结果和导出后新增的交易均保留，余额与汇总将重新计算。")
        }
        .fileExporter(
            isPresented: $isExporting,
            document: snapshot.map { LedgerCSVDocument(data: $0.data) },
            contentTypes: [.commaSeparatedText],
            defaultFilename: snapshot?.filename,
            onCompletion: { result in handleCompletion(result, sessionID: currentSession?.id) },
            onCancellation: {
                guard deletionSession?.id == currentSession?.id,
                      deletionSession?.phase == .exporting else { return }
                deletionSession?.cancel()
                completionMessage = "已取消导出，账本和原文均保留。"
                errorMessage = nil
            }
        )
    }

    private func clearResult() {
        guard !isExporting else { return }
        deletionSession?.cancel()
        deletionSession = nil
        showDeletionConfirmation = false
        deletionMessage = nil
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
            let generated = try LedgerCSVExporter.generate(in: modelContext.container,
                startDate: startDate, endDate: endDate)
            snapshot = generated
            deletionSession = ExportDeletionSession(snapshot: generated)
            isExporting = true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? "无法生成 CSV，请重试读取本机账本。"
        }
    }

    private func handleCompletion(_ result: Result<URL, Error>, sessionID: UUID?) {
        guard let sessionID, deletionSession?.id == sessionID,
              deletionSession?.phase == .exporting else { return }
        switch result {
        case .success:
            deletionSession?.exportCompleted()
            completionMessage = "系统已完成导出，请到所选位置核对文件。账本和原文均保留。"
            errorMessage = nil
        case .failure(let error):
            deletionSession?.cancel()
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

    private func prepareDeletion() {
        guard let session = deletionSession else { return }
        errorMessage = nil
        do {
            let request = try session.prepareDeletion(in: modelContext.container)
            if request.count == 0 {
                session.cancel()
                deletionMessage = "本次导出的交易均已不存在，未执行删除。"
            } else {
                showDeletionConfirmation = true
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
        }
    }

    private func delete(session: ExportDeletionSession, confirmationID: UUID) {
        guard deletionSession?.id == session.id else { return }
        do {
            let result = try session.delete(confirmationID: confirmationID, in: modelContext.container)
            completionMessage = nil
            deletionMessage = "已删除 \(result.deletedCount) 笔已导出交易。原文、候选及其他交易均保留。"
            if result.missingCount > 0 {
                deletionMessage! += "另有 \(result.missingCount) 笔此前已不存在。"
            }
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
            completionMessage = nil
        }
    }
}
