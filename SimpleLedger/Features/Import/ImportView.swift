import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// 3.0 designs 19–23 (SPEC §11): CSV import. Initial → file read and
/// confirmed (or the whole file refused with reasons) → done. Nothing is
/// written before "确认导入".
struct ImportView: View {
    private enum Phase {
        case idle
        case ready(name: String, data: Data, preview: LedgerCSVImportPreview)
        case failed(name: String, rows: Int, failure: LedgerCSVImportFailure)
        case done(LedgerCSVImportResult)
    }

    @Environment(\.modelContext) var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isBeta) private var isBeta
    @State private var phase: Phase = .idle
    @State private var choosingFile = false
    @State private var promptExpanded = false
    @State private var copied = false
    @State private var errorMessage: String?
    @State var skipsDuplicates = true
    @State private var batches: [LedgerCSVImportBatch] = []

    var body: some View {
        PageList {
            switch phase {
            case .idle:
                if isBeta { betaChooseSection } else { chooseSection }
                if !batches.isEmpty { ImportBatchesSection(batches: batches, reload: loadBatches) }
                promptSection
            case let .ready(name, data, preview):
                if isBeta {
                    betaReadySections(name: name, data: data, preview: preview)
                } else {
                    fileSection(name: name, detail: String(localized: "已读取，格式没问题"))
                    readySections(data: data, preview: preview)
                }
            case let .failed(name, rows, failure):
                fileSection(name: name, detail: String(localized: "共 \(rows) 行"))
                failedSections(failure)
                promptSection
            case let .done(result):
                doneSections(result)
            }
        }
        .onAppear(perform: loadBatches)
        .navigationTitle(isBeta ? "导入 CSV" : "导入")
        .innerTitleMode(classic: .large)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            if case let .success(url) = result { read(url) }
        }
        .alert("无法读取文件", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    // MARK: Sections

    /// 3.1 design 03a: two tiles. 从文件导入 is the 3.0 flow, unchanged;
    /// 从剪贴板粘贴 reads「其他 AI」's CSV into 待确认, exactly like coming back
    /// to the app with it (the result shows as a toast and opens 待确认).
    private var chooseSection: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                importTile(icon: "doc", title: "从文件导入", subtitle: "选择 CSV 文件", action: chooseFile)
                    .accessibilityIdentifier("importChooseFile")
                importTile(icon: "doc.on.clipboard", title: "从剪贴板粘贴", subtitle: "粘贴 AI 生成的 CSV") {
                    OtherAITranscription.shared.pasteNow(in: modelContext.container)
                }
                .accessibilityIdentifier("importPasteClipboard")
            }
            .fixedSize(horizontal: false, vertical: true)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } footer: {
            Text("从文件导入：只认本 App 导出的格式，导入的记录只作历史。从剪贴板粘贴：读其他 AI 给的结果，放进历史记录的「待确认」，确认后才入账。").pageNote()
        }
    }

    private func importTile(icon: String, title: LocalizedStringKey, subtitle: LocalizedStringKey,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 40, height: 40)
                    .background(Color.accentColor.opacity(0.18), in: .rect(cornerRadius: 12))
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(16)
            .cardBackground()
        }
        .buttonStyle(.plain)
    }

    private var promptSection: some View {
        let prompt = LedgerCSVImportPrompt.text(accountNames: accountNames)
        return Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Text(prompt)
                        .font(.subheadline)
                        .lineLimit(promptExpanded ? nil : 3)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("importPrompt")
                    Spacer(minLength: 8)
                    Button(copied ? "已复制" : "复制") {
                        UIPasteboard.general.string = prompt
                        copied = true
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .accessibilityIdentifier("importCopyPrompt")
                }
                Button(promptExpanded ? "收起" : "展开全部") { promptExpanded.toggle() }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("importExpandPrompt")
            }
        } header: {
            Text("AI 转换提示词")
        } footer: {
            Text("旧版 2.x 的 CSV 或别处的账，可以把文件和这段提示词一起交给 Claude、ChatGPT 等 AI，转成合规格式后再导入。").pageNote()
        }
    }

    private func fileSection(name: String, detail: String) -> some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "doc").foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).lineLimit(1)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Button("换一个", action: chooseFile)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("importChangeFile")
            }
            .accessibilityIdentifier("importFile")
        }
    }

    @ViewBuilder
    private func readySections(data: Data, preview: LedgerCSVImportPreview) -> some View {
        Section("导入前确认") {
            LabeledContent("行数", value: String(localized: "\(preview.rowCount + (skipsDuplicates ? preview.duplicateCount : 0)) 条"))
                .accessibilityIdentifier("importRowCount")
            LabeledContent("日期范围", value: preview.rowCount == 0
                           ? String(localized: "没有新的记录") : Self.range(preview.firstDate, preview.lastDate))
                .accessibilityIdentifier("importDateRange")
        }
        if preview.duplicateCount > 0 {
            Section {
                Toggle("跳过账本里已有的 \(preview.duplicateCount) 条", isOn: Binding(
                    get: { skipsDuplicates },
                    set: { skipsDuplicates = $0; refreshPreview(data) }))
                    .tint(.green)
                    .accessibilityIdentifier("importSkipDuplicates")
            } footer: {
                Text("日期、类型、内容和金额都一样的，算已有的记录。").pageNote()
            }
        }
        if !preview.expenses.isEmpty {
            Section("支出合计") {
                ForEach(preview.expenses, id: \.currency) { total in
                    totalRow(total.currency, total.cents, income: false)
                }
            }
        }
        if !preview.incomes.isEmpty {
            Section("收入合计") {
                ForEach(preview.incomes, id: \.currency) { total in
                    totalRow(total.currency, total.cents, income: true)
                }
            }
        }
        Section {
            Button {
                commit(data, count: preview.rowCount)
            } label: {
                Text("确认导入 \(preview.rowCount) 条").primaryLabelFrame()
            }
            .primaryActionStyle()
            .disabled(preview.rowCount == 0)
            .accessibilityIdentifier("importConfirm")
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            Text("导入的记录只作历史，不改变账户余额。").textCase(nil)
        }
    }

    private func totalRow(_ currency: String, _ cents: Int64, income: Bool) -> some View {
        HStack {
            Text(currency).foregroundStyle(.secondary)
            Spacer()
            Text((income ? "+" : "") + Money.unsignedGrouped(cents, currency: currency))
                .font(.body.weight(.semibold)).monospacedDigit()
                .foregroundStyle(income ? Color.green : Color.primary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(income ? "收入" : "支出") \(currency)")
        .accessibilityValue(Money.display(cents, currency: currency))
        .accessibilityIdentifier("import\(income ? "Income" : "Expense")-\(currency)")
    }

    @ViewBuilder
    private func failedSections(_ failure: LedgerCSVImportFailure) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("整个文件没有导入").font(.headline).foregroundStyle(.red)
                Text(failureDetail(failure)).font(.subheadline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("importFailed")
            .listRowBackground(Color.red.opacity(0.14))
        }
        switch failure {
        case let .format(issues):
            Section {
                ForEach(Array(issues.prefix(10).enumerated()), id: \.offset) { _, issue in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("第 \(issue.line) 行").font(.subheadline.weight(.semibold))
                        Text(issue.reason).font(.subheadline)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("importIssue")
                }
            } header: {
                Text("出错的行")
            } footer: {
                if issues.count > 10 { Text("只列出前 10 处，还有 \(issues.count - 10) 处没有列出。").pageNote() }
            }
        case let .accounts(names):
            Section("对不上的账户名（共 \(names.count) 个）") {
                ForEach(names, id: \.self) { name in
                    Text(name).accessibilityIdentifier("importUnknownAccount")
                }
            }
        }
        Section {
            Button("重新选择文件", action: chooseFile)
                .frame(maxWidth: .infinity)
                .fontWeight(.semibold)
                .betaLink()
                .accessibilityIdentifier("importChooseAgain")
        }
    }

    @ViewBuilder
    private func doneSections(_ result: LedgerCSVImportResult) -> some View {
        Section {
            VStack(spacing: 14) {
                Image(systemName: "checkmark")
                    .font(.title.weight(.bold)).foregroundStyle(.green)
                    .frame(width: 64, height: 64)
                    .background(Color.green.opacity(0.15), in: Circle())
                Text("已导入 \(result.count) 条记录").font(.title3.weight(.bold))
                    .accessibilityIdentifier("importDone")
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(isBeta ? .hidden : .automatic)
        }
        Section {
            LabeledContent("导入条数", value: String(localized: "\(result.count) 条"))
            LabeledContent("日期范围", value: Self.range(result.firstDate, result.lastDate))
        } footer: {
            Text("这些记录只作历史，账户余额没有变化。导错了，可以回到导入页整批撤销。").pageNote()
        }
        Section {
            Button { dismiss() } label: { Text("完成").primaryLabelFrame() }
                .primaryActionStyle()
                .accessibilityIdentifier("importFinish")
                .listRowSeparator(isBeta ? .hidden : .automatic)
                .listRowInsets(isBeta ? nil : EdgeInsets())
                .listRowBackground(Color.clear)
        }
    }

    // MARK: Actions

    private var accountNames: [String] {
        ((try? AccountStore.groups(in: modelContext.container)) ?? []).map(\.name)
    }

    private func loadBatches() {
        batches = (try? LedgerCSVImportBatches.load(in: modelContext.container)) ?? []
    }

    func chooseFile() {
        #if DEBUG
        if let file = Stage30ImportTestSupport.injectedFile {
            load(name: file.name, data: file.data)
            return
        }
        #endif
        choosingFile = true
    }

    private func read(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            load(name: url.lastPathComponent, data: try Data(contentsOf: url))
        } catch {
            errorMessage = String(localized: "文件读不出来，请换一个文件再试。")
        }
    }

    private func load(name: String, data: Data) {
        skipsDuplicates = true
        let rows = max(0, ((try? LedgerCSVFormat.rows(data)) ?? []).count - 1)
        do {
            phase = .ready(name: name, data: data,
                           preview: try LedgerCSVImporter.preview(data, skippingDuplicates: true,
                                                                  in: modelContext.container))
        } catch let failure as LedgerCSVImportFailure {
            phase = .failed(name: name, rows: rows, failure: failure)
        } catch {
            errorMessage = String(localized: "文件读不出来，请换一个文件再试。")
        }
    }

    func refreshPreview(_ data: Data) {
        guard case let .ready(name, _, _) = phase,
              let preview = try? LedgerCSVImporter.preview(data, skippingDuplicates: skipsDuplicates,
                                                           in: modelContext.container) else { return }
        phase = .ready(name: name, data: data, preview: preview)
    }

    func commit(_ data: Data, count: Int) {
        do {
            phase = .done(try LedgerCSVImporter.commit(data, expectedCount: count,
                                                         skippingDuplicates: skipsDuplicates, in: modelContext.container))
        } catch let failure as LedgerCSVImportFailure {
            phase = .failed(name: "", rows: count, failure: failure)
        } catch {
            errorMessage = String(localized: "导入没有完成，没有写入任何记录。请重试。")
        }
    }

    private func failureDetail(_ failure: LedgerCSVImportFailure) -> String {
        switch failure {
        case .format: String(localized: "下面这些行有问题，改好后重新选择文件。")
        case .accounts: String(localized: "文件里有账户名在 App 里找不到。请先去账户页建好这些账户，名字要和文件里写的完全一样，再重新导入。")
        }
    }

    static func range(_ first: Date, _ last: Date) -> String {
        let a = TransactionDetailReader.format(first, "yyyy年M月d日")
        let b = TransactionDetailReader.format(last, "yyyy年M月d日")
        return a == b ? a : "\(a)–\(b)"
    }
}
