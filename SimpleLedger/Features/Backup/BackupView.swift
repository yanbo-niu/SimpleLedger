import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// 3.6 设置 › 备份和恢复: save everything to one file; pick a file, see what is
/// in it, and replace the current records after a destructive confirmation.
/// The replacement itself happens at the next launch (`StoreRestore`).
struct BackupView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.isBeta) private var isBeta
    @State private var document: BackupDocument?
    @State private var isExporting = false
    @State private var isChoosing = false
    @State private var fileName = ""
    @State private var savedMessage: String?
    @State private var checked: StoreRestore.Checked?
    /// The chosen file, shown in Beta 版.
    @State private var chosenName = ""
    @State private var confirming = false
    @State private var staged = false
    @State private var errorMessage: String?

    var body: some View {
        PageList {
            if isBeta { betaSections } else { classicSections }
        }
        .navigationTitle("备份和恢复")
        .innerTitleMode(classic: .large)
        .fileExporter(isPresented: $isExporting, document: document, contentType: .json,
                      defaultFilename: fileName) { result in
            document = nil
            switch result {
            case let .success(url): savedMessage = String(localized: "已保存：\(url.lastPathComponent)")
            case .failure: errorMessage = String(localized: "文件没有保存成功，请再试一次。")
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.json]) { result in
            if case let .success(url) = result { read(url) }
        }
        .alert("用备份替换现在的记录？", isPresented: $confirming) {
            Button("替换", role: .destructive, action: stage)
            Button("取消", role: .cancel) {}
        } message: {
            Text("App 里现在的账目、账户、原文和待确认的记录都会换成备份里的。备份之后新记的内容会没有。")
        }
        .alert("没有完成", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .fullScreenCover(isPresented: $staged) {
            RestoreReadyView {
                StoreRestore.cancel(for: modelContext.container)
                staged = false
            }
        }
    }

    @ViewBuilder
    private var classicSections: some View {
        Section {
            Button(action: backUp) { Label("备份到文件", systemImage: "square.and.arrow.up") }
                .accessibilityIdentifier("backupCreate")
            if let savedMessage {
                Text(savedMessage).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("backupSaved")
            }
        } footer: {
            Text("一个文件，包含全部账目、账户、原文和待确认的记录，不包含 API Key。文件没有加密，请存在只有自己能看到的地方。")
        }
        Section {
            Button(action: chooseFile) { Label("选择备份文件", systemImage: "doc") }
                .accessibilityIdentifier("backupChoose")
        } header: {
            Text("恢复")
        } footer: {
            Text("先选文件看看里面有什么，确认后才会恢复。")
        }
        if let summary = checked?.summary { previewSections(summary) }
    }

    /// Screen 65.
    @ViewBuilder
    private var betaSections: some View {
        Section {
            BetaIntro(text: String(localized: "备份里有全部账目、原话、聊天和账户，不含 API Key。文件没有加密，请自己收好。"))
            BetaMainButton(title: String(localized: "备份到文件"), action: backUp)
                .accessibilityIdentifier("backupCreate")
            if let savedMessage {
                Text(savedMessage).pageNote().listRowSeparator(.hidden).accessibilityIdentifier("backupSaved")
            }
        }
        Section {
            if let summary = checked?.summary {
                LabeledContent("文件", value: chosenName)
                LabeledContent("备份时间", value: AppDateFormat.string(LedgerClock.wall(summary.createdAt), "yyyy年M月d日 HH:mm"))
                LabeledContent("账目", value: String(localized: "\(summary.transactions) 笔"))
                    .accessibilityIdentifier("backupTransactions")
                LabeledContent("原话", value: String(localized: "\(summary.notes) 条"))
                LabeledContent("账户币种", value: String(localized: "\(summary.accounts) 个"))
                Button { confirming = true } label: {
                    Text("用这个备份替换现在的记录").chatFont(17, .medium).foregroundStyle(ChatStyle.danger)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay { Capsule().strokeBorder(ChatStyle.line, lineWidth: 1) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .listRowSeparator(.hidden, edges: .bottom)
                .accessibilityIdentifier("backupRestore")
            }
            Button(checked == nil ? "选择备份文件" : "换一个文件", action: chooseFile)
                .foregroundStyle(ChatStyle.link)
                .listRowSeparator(checked == nil ? .visible : .hidden, edges: .top)
                .accessibilityIdentifier("backupChoose")
        } header: {
            Text("从备份恢复")
        } footer: {
            Text(checked == nil ? "先选文件看看里面有什么，确认后才会恢复。" : "现在的记录会被换掉。替换前会再问你一次。").pageNote()
        }
    }

    @ViewBuilder
    private func previewSections(_ summary: StoreBackupSummary) -> some View {
        Section("这个备份里有") {
            LabeledContent("备份时间", value: AppDateFormat.string(LedgerClock.wall(summary.createdAt), "yyyy年M月d日 HH:mm"))
            LabeledContent("账目", value: String(localized: "\(summary.transactions) 条"))
                .accessibilityIdentifier("backupTransactions")
            LabeledContent("原文", value: String(localized: "\(summary.notes) 条"))
            LabeledContent("账户币种", value: String(localized: "\(summary.accounts) 个"))
        }
        Section {
            Button("用这个备份替换现在的记录", role: .destructive) { confirming = true }
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("backupRestore")
        }
    }

    private func backUp() {
        savedMessage = nil
        guard !RawEntryTranscriber.shared.isProcessing else { return fail(StoreBackupError.busy) }
        do {
            let data = try StoreBackupMaker.make(from: modelContext.container)
            fileName = StoreBackupMaker.fileName()
            #if DEBUG
            if let file = Stage36BackupTestSupport.file {
                try data.write(to: file)
                savedMessage = String(localized: "已保存：\(fileName)")
                return
            }
            #endif
            document = BackupDocument(data: data)
            isExporting = true
        } catch {
            fail(error)
        }
    }

    private func chooseFile() {
        #if DEBUG
        if let file = Stage36BackupTestSupport.file { return read(file) }
        #endif
        isChoosing = true
    }

    private func read(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        checked = nil
        chosenName = url.deletingPathExtension().lastPathComponent
        guard let data = try? Data(contentsOf: url) else {
            errorMessage = String(localized: "文件读不出来，请换一个文件再试。")
            return
        }
        do { checked = try StoreRestore.check(data) } catch { fail(error) }
    }

    private func stage() {
        guard let checked else { return }
        guard !RawEntryTranscriber.shared.isProcessing else { return fail(StoreBackupError.busy) }
        do {
            try StoreRestore.stage(checked, for: modelContext.container)
            staged = true
        } catch {
            errorMessage = String(localized: "没有开始恢复，现在的记录没有变化。请再试一次。")
        }
    }

    private func fail(_ error: Error) {
        errorMessage = (error as? StoreBackupError)?.errorDescription ?? StoreBackupError.copyFailed.errorDescription
    }
}

/// Covers the app until it is closed, so nothing is recorded that the restore
/// would then replace.
private struct RestoreReadyView: View {
    let onCancel: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("备份已准备好", systemImage: "checkmark.circle")
        } description: {
            Text("轻点「关闭简记」，再从桌面打开一次，就会换成备份里的记录。")
        } actions: {
            // The database can only be replaced while the app is not running.
            Button("关闭简记") { exit(0) }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("restoreCloseApp")
            Button("不恢复了", action: onCancel)
                .accessibilityIdentifier("restoreCancel")
        }
        .interactiveDismissDisabled()
    }
}

nonisolated struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
