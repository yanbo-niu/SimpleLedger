import SwiftData
import SwiftUI

struct RawEntryHistoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var filter: RawEntryHistoryFilter = .untranscribed
    @State private var records: [RawEntryHistoryRecord] = []
    @State private var loadFailed = false

    private var visibleRecords: [RawEntryHistoryRecord] {
        RawEntryHistoryPresentation.records(records, filter: filter)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("转录状态", selection: $filter) {
                ForEach(RawEntryHistoryFilter.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .padding()
            .accessibilityIdentifier("rawEntryHistoryFilter")

            if loadFailed {
                ContentUnavailableView {
                    Label("无法读取历史记录", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("请重试读取本机保存的原文。")
                } actions: {
                    Button("重试读取", action: loadRecords)
                }
            } else if visibleRecords.isEmpty {
                ContentUnavailableView(
                    filter == .untranscribed ? "暂无未转录记录" : "暂无已转录记录",
                    systemImage: "doc.text",
                    description: Text("这里只展示已保存的原文。")
                )
                .accessibilityIdentifier("rawEntryHistoryEmptyState")
            } else {
                List(visibleRecords) { record in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: record.originalText)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        Text(RawEntryHistoryPresentation.timestampText(record.createdAt))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(RawEntryHistoryPresentation.statusText(record.status))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("rawEntryHistoryRow")
                }
                .accessibilityIdentifier("rawEntryHistoryList")
            }
        }
        .navigationTitle("历史记录")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadRecords)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { loadRecords() }
        }
    }

    private func loadRecords() {
        do {
            records = try RawEntryHistoryReader.load(in: modelContext.container)
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }
}
