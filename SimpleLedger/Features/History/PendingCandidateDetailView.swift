import SwiftData
import SwiftUI

/// Read-only local review. There is deliberately no editing or approval action.
struct PendingCandidateDetailView: View {
    let sourceID: UUID
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var group: PendingCandidateSnapshot?
    @State private var accountNames: [UUID: String] = [:]
    @State private var failed = false

    var body: some View {
        List {
            if let group {
                Section {
                    Text("候选已保存到本机，尚未入账，不计入余额或支出。")
                    Text("当前可查看候选，编辑与批准尚未开放。")
                        .foregroundStyle(.secondary)
                    Text("共 \(group.candidates.count) 笔候选")
                        .accessibilityIdentifier("candidateCount")
                }
                Section("原始记录") {
                    Text(verbatim: group.source.originalText).textSelection(.enabled)
                    Text(RawEntryHistoryPresentation.timestampText(group.source.createdAt))
                        .font(.caption).monospacedDigit()
                        .accessibilityIdentifier("candidateSourceTimestamp")
                }
                if !group.ambiguities.isEmpty {
                    Section("整组待补充或复核") {
                        ForEach(Array(group.ambiguities.enumerated()), id: \.offset) { _, reason in
                            Text(verbatim: reason)
                        }
                    }
                }
                if group.candidates.isEmpty {
                    Text("未提取到交易候选，处理结果仍待确认。")
                }
                ForEach(Array(group.candidates.enumerated()), id: \.element.id) { index, candidate in
                    Section("候选 \(index + 1) · 尚未入账") {
                        Text(verbatim: candidate.transactionDescription)
                        LabeledContent("日期", value: candidate.transactionDate.map {
                            RawEntryHistoryPresentation.timestampText($0).components(separatedBy: " ")[0]
                        } ?? "待补充")
                        LabeledContent("实际个人收支 SGD", value: amount(candidate.actualAmountCents))
                        LabeledContent("类型／用途", value: candidate.type.map { LedgerPresentation.typeName($0) } ?? "待确认")
                        LabeledContent("分类", value: candidate.category?.displayName ?? "未指定／不适用")
                        LabeledContent("支付方式", value: paymentText(candidate.paymentMethod))
                        if candidate.movements.isEmpty {
                            Text("无 SGD 账户变化建议").foregroundStyle(.secondary)
                        }
                        ForEach(Array(candidate.movements.enumerated()), id: \.offset) { _, movement in
                            LabeledContent(movement.accountID.flatMap { accountNames[$0] } ?? "账户待补充或不可用",
                                           value: "SGD \(amount(movement.deltaCents))")
                        }
                        if let merchant = candidate.merchantOrLocation { LabeledContent("商家／地点", value: merchant) }
                        if let notes = candidate.notes { LabeledContent("备注", value: notes) }
                        Text("原文依据：\(candidate.sourceExcerpt)").font(.caption)
                        ForEach(Array(candidate.ambiguities.enumerated()), id: \.offset) { _, reason in
                            Text("待补充／复核：\(reason)").foregroundStyle(.secondary)
                        }
                    }
                }
            } else if failed {
                Text("无法读取本机候选，原始记录未被改动。")
                Button("重试读取", action: load)
            }
        }
        .accessibilityIdentifier("candidateDetail")
        .navigationTitle("待确认候选")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        .onAppear(perform: load)
    }

    private func amount(_ cents: Int64?) -> String {
        guard let cents else { return "待补充" }
        return (cents > 0 ? "+" : "") + SGDAmount.formatted(cents)
    }

    private func paymentText(_ method: PaymentMethod?) -> String {
        switch method {
        case .rmb: "人民币支付"
        case .sgdAccount: "SGD 账户"
        case nil: "未指定／待确认"
        }
    }

    private func load() {
        do {
            group = try PendingCandidateReader.load(sourceID: sourceID, in: modelContext.container)
            let context = ModelContext(modelContext.container)
            context.autosaveEnabled = false
            var descriptor = FetchDescriptor<SGDAccount>()
            descriptor.includePendingChanges = false
            accountNames = Dictionary(try context.fetch(descriptor).map { ($0.id, $0.name) },
                                      uniquingKeysWith: { first, _ in first })
            failed = group == nil
        } catch {
            group = nil
            failed = true
        }
    }
}
