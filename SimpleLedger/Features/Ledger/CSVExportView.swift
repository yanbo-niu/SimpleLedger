import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct CSVExportView: View {
    /// Opened as a sheet of its own, not pushed.
    var isPresented = false
    @Environment(\.isBeta) private var isBeta
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var startDate = FinancialSummaryCalendar.interval(for: .month, containing: LedgerClock.now).start
    @State private var endDate = LedgerClock.now
    @State private var snapshot: LedgerCSVSnapshot?
    @State private var isExporting = false
    @State private var errorMessage: String?
    @State private var completionMessage: String?
    @State private var deletionSession: ExportDeletionSession?
    @State private var showDeletionConfirmation = false
    @State private var deletionMessage: String?
    @State private var previewCount: Int?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let currentSession = deletionSession
        PageForm {
            if isBeta { betaSections } else { classicSections }
        }
        .bottomActionBar(isPresented: !isBeta) {
            Button(action: export) {
                Label("导出并保存到「文件」", systemImage: "square.and.arrow.up").primaryLabelFrame()
            }
            .primaryActionStyle()
            .disabled(isExporting)
            .accessibilityIdentifier("csvExport")
        }
        .navigationTitle("导出 CSV")
        .innerTitleMode()
        .toolbar {
            // From Beta 版's settings the page already has a back button.
            if !isBeta || isPresented {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("关闭", systemImage: "xmark") }
                        .tint(.primary)
                        .disabled(isExporting)
                        .accessibilityIdentifier("csvClose")
                }
            }
        }
        .onAppear(perform: refreshPreview)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
        .onChange(of: startDate) { _, _ in clearResult(); refreshPreview() }
        .onChange(of: endDate) { _, _ in clearResult(); refreshPreview() }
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
                completionMessage = String(localized: "已取消导出，账本和原文均保留。")
                errorMessage = nil
            }
        )
    }

    @ViewBuilder
    private var classicSections: some View {
        Section {
            DatePicker("开始", selection: $startDate, displayedComponents: .date)
                .accessibilityIdentifier("csvStartDate")
            DatePicker("结束", selection: $endDate, displayedComponents: .date)
                .accessibilityIdentifier("csvEndDate")
        } header: {
            Text("日期范围（含首尾两天）")
        } footer: {
            Text("按记录的日期导出。").pageNote()
        }
        .disabled(isExporting)

        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("将导出").font(.subheadline).foregroundStyle(.secondary)
                Text(previewCount.map { String(localized: "\($0) 笔交易") } ?? "—")
                    .font(.system(size: 40, weight: .bold)).monospacedDigit()
                    .accessibilityIdentifier("csvPreviewCount")
                Text("只包含已入账的交易。未转录的原文和待确认的候选不会导出。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)

            results
        }

        if !(deletionSession.map { $0.phase == .exported || $0.phase == .confirming } ?? false) {
            Section {
                Text("删除本次导出的交易…")
                    .foregroundStyle(.red.opacity(0.45))
                    .accessibilityIdentifier("csvDeletePlaceholder")
            } header: {
                Text("导出后")
            } footer: {
                Text("默认保留。导出成功后才能删除，会先确认文件已保存，再二次确认；原文不会被删除。").pageNote()
            }
        }

        deletionSection

        Section("文件说明") {
            Text("UTF-8 CSV，每笔交易一行。金额按各自币种输出，不同币种不相加；最多两个账户的变化分别列出。")
            Text("可能被表格识别为公式或数字的文本会添加“文本：”前缀；金额保持数值，原文字完整保留在前缀后。")
            Text("CSV 是账本明细，不是可完整恢复应用的备份。")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    /// Screen 66.
    @ViewBuilder
    private var betaSections: some View {
        Section {
            BetaDateRow(title: String(localized: "从"), date: $startDate, id: "csvStartDate")
            BetaDateRow(title: String(localized: "到"), date: $endDate, id: "csvEndDate")
        }
        .disabled(isExporting)
        Section {
            BetaCount(number: previewCount.map { String($0) } ?? "—", words: String(localized: "笔会导出"))
                .accessibilityIdentifier("csvPreviewCount")
            BetaMainButton(title: String(localized: "导出并保存"), action: export)
                .disabled(isExporting)
                .accessibilityIdentifier("csvExport")
            Group { results }.pageNote().listRowSeparator(.hidden)
        } footer: {
            Text("只导出已入账的。导出后账目都在；保存好文件以后，可以再选要不要删掉刚导出的这些。").pageNote()
        }
        deletionSection
    }

    @ViewBuilder
    private var results: some View {
        if let snapshot {
            Text("本次文件：\(snapshot.transactionIDs.count) 笔交易")
                .accessibilityIdentifier("csvExportCount")
            if snapshot.transactionIDs.isEmpty {
                Text("所选日期范围内没有已入账的交易，文件仅包含列标题。")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("csvEmptyRange")
            }
            if !snapshot.excludedTransactionIDs.isEmpty {
                Text("本期另有 \(snapshot.excludedTransactionIDs.count) 笔待核对的交易未导出，请在账本中处理。")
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
    }

    @ViewBuilder
    private var deletionSection: some View {
        if let session = deletionSession,
           session.phase == .exported || session.phase == .confirming,
           !session.snapshot.transactionIDs.isEmpty {
            Section {
                Text("本次选中：\(session.snapshot.transactionIDs.count) 笔已导出交易")
                    .accessibilityIdentifier("csvDeletionCount")
                Toggle("我已在保存位置确认 CSV 文件已保存", isOn: Binding(
                    get: { session.fileSavedConfirmed },
                    set: { session.setFileSavedConfirmed($0) }
                ))
                .accessibilityIdentifier("csvFileSavedConfirmation")
                Button("保留全部交易") {
                    session.cancel()
                    deletionMessage = String(localized: "已保留全部交易。")
                }
                .accessibilityIdentifier("csvKeepTransactions")
                Button("删除本次已导出交易", role: .destructive, action: prepareDeletion)
                    .disabled(!session.fileSavedConfirmed || session.phase != .exported)
                    .accessibilityIdentifier("csvDeleteExported")
            } header: {
                Text("导出后")
            } footer: {
                Text("导出完成不代表文件已永久保存。交易默认保留；如需删除，请先检查文件，下一步还需确认删除笔数。仅处理本次文件中的交易，不删除原文或候选。").pageNote()
            }
        }
    }

    /// Read-only count from the same generator the export uses; writes nothing.
    private func refreshPreview() {
        previewCount = (try? LedgerCSVExporter.generate(in: modelContext.container,
                                                        startDate: startDate, endDate: endDate))?.transactionIDs.count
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
                ?? String(localized: "无法生成 CSV，请重试读取本机账本。")
        }
    }

    private func handleCompletion(_ result: Result<URL, Error>, sessionID: UUID?) {
        guard let sessionID, deletionSession?.id == sessionID,
              deletionSession?.phase == .exporting else { return }
        switch result {
        case .success:
            deletionSession?.exportCompleted()
            completionMessage = String(localized: "系统已完成导出，请到所选位置核对文件。账本和原文均保留。")
            errorMessage = nil
        case .failure(let error):
            deletionSession?.cancel()
            let failure = error as NSError
            if failure.domain == NSCocoaErrorDomain && failure.code == NSUserCancelledError {
                completionMessage = String(localized: "已取消导出，账本和原文均保留。")
                errorMessage = nil
            } else {
                completionMessage = nil
                errorMessage = String(localized: "文件导出未完成，请重试并检查保存位置。账本和原文均保留。")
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
                deletionMessage = String(localized: "本次导出的交易均已不存在，未执行删除。")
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
            deletionMessage = String(localized: "已删除 \(result.deletedCount) 笔已导出交易。原文、候选及其他交易均保留。")
            if result.missingCount > 0 {
                deletionMessage! += String(localized: "另有 \(result.missingCount) 笔此前已不存在。")
            }
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
            completionMessage = nil
        }
        refreshPreview()
    }
}
