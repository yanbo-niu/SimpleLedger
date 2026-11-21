import SwiftData
import SwiftUI

/// 3.0 first launch after upgrading a 2.x store: explains that 3.0 starts from
/// blank records, offers a CSV backup first, and clears only after a second,
/// destructive confirmation (PROPOSAL 3.10, 用户 2026-11-21 选择). There is no
/// "later" (用户确认), so old and new records never mix.
struct ClearOldRecordsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var exporting = false
    @State private var confirming = false
    @State private var clearing = false
    @State private var errorMessage: String?
    let onCleared: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("欢迎使用简记 3.0")
                            .font(.title2.bold())
                        Text("3.0 支持多种币种，账本从空白开始。")
                        Text("确认后，账本里以前的收入、支出和转账会全部删除，不能恢复。每个账户现在的余额会保留下来，作为它的初始余额，所以余额不变。原文和还没确认的记录都会保留。")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("clearOldRecordsExplanation")
                }
                Section {
                    Button {
                        exporting = true
                    } label: {
                        Label("先导出 CSV 备份（推荐）", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("clearOldRecordsExport")
                } footer: {
                    Text("CSV 只是留底，导出后再回来清空。")
                }
                Section {
                    Button(role: .destructive) {
                        confirming = true
                    } label: {
                        Text("清空旧记录，开始使用 3.0").frame(maxWidth: .infinity)
                    }
                    .disabled(clearing)
                    .accessibilityIdentifier("clearOldRecordsStart")
                }
            }
            .navigationTitle("开始使用 3.0")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $exporting) {
                NavigationStack { CSVExportView() }
            }
            .confirmationDialog("确定清空所有旧记录？", isPresented: $confirming, titleVisibility: .visible) {
                Button("清空旧记录", role: .destructive, action: clear)
                    .accessibilityIdentifier("clearOldRecordsConfirm")
                Button("取消", role: .cancel) { }
            } message: {
                Text("以前的收入、支出和转账会全部删除，不能恢复；账户余额不变。")
            }
            .alert("没有清空", isPresented: Binding(get: { errorMessage != nil },
                                                set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func clear() {
        clearing = true
        defer { clearing = false }
        do {
            try OldRecordsClearing.clear(in: modelContext.container)
            onCleared()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
