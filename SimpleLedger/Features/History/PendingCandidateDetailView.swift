import SwiftData
import SwiftUI

/// Every mutation is explicit; leaving this page only dismisses its value snapshots.
struct PendingCandidateDetailView: View {
    let sourceID: UUID
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var group: PendingCandidateSnapshot?
    @State private var aiSummary: String?
    @State private var accountNames: [UUID: String] = [:]
    @State private var failed = false
    @State private var store = CandidateReviewStore()
    @State private var editingSession: CandidateEditingSession?
    @State private var pendingApproval: CandidateApprovalRequest?
    @State private var showsApproval = false
    @State private var pendingDeletion: CandidateDeletion?
    @State private var showsDeletion = false
    @State private var showsGroupResolution = false
    @State private var resolutionRevision: Int?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if let group {
                Section {
                    if group.isCompleted {
                        Text(group.postedTransactionIDs.isEmpty
                             ? "已处理，无需入账。没有创建正式交易。"
                             : "已批准入账，共 \(group.postedTransactionIDs.count) 笔。")
                            .accessibilityIdentifier("candidateCompletion")
                        Text("这里保留批准时的内容。正式交易的后续修改和删除请前往账本。")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("候选已保存到本机，尚未入账，不计入余额或支出。")
                        Text("请逐笔核对，可编辑、删除错误项或添加遗漏项；最后明确批准整组。")
                            .foregroundStyle(.secondary)
                        Text("账户建议可能由 AI 根据语义和支付习惯推断，可在批准前修改。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("共 \(group.candidates.count) 笔候选")
                        .accessibilityIdentifier("candidateCount")
                }
                Section("原始记录") {
                    Text(verbatim: group.source.originalText).textSelection(.enabled)
                    Text(RawEntryHistoryPresentation.timestampText(group.source.createdAt))
                        .font(.caption).monospacedDigit()
                        .accessibilityIdentifier("candidateSourceTimestamp")
                }
                if !group.isCompleted, let summary = aiSummary {
                    Section("AI 理解") {
                        Text(verbatim: summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("candidateAISummary")
                    }
                }
                if !group.ambiguities.isEmpty {
                    Section("整组待补充或复核") {
                        ForEach(Array(group.ambiguities.enumerated()), id: \.offset) { _, reason in
                            Text(verbatim: reason)
                        }
                        if !group.isCompleted {
                            Button("确认已解决整组疑问") {
                                resolutionRevision = group.revision
                                showsGroupResolution = true
                            }
                            .accessibilityIdentifier("candidateResolveGroup")
                        }
                    }
                }
                if group.candidates.isEmpty && !group.isCompleted {
                    Text("目前没有交易候选。可添加遗漏项，或明确确认本条原文无需入账。")
                }
                ForEach(Array(group.candidates.enumerated()), id: \.element.id) { index, candidate in
                    Section(group.isCompleted ? "批准时的第 \(index + 1) 笔" : "候选 \(index + 1) · 尚未入账") {
                        candidateDetails(candidate)
                        if !group.isCompleted {
                            Button("查看并编辑候选 \(index + 1)") {
                                cancelConfirmations()
                                editingSession = CandidateEditingSession(
                                    groupID: group.id, revision: group.revision,
                                    source: group.source, draft: CandidateEditDraft(candidate: candidate), isNew: false)
                            }
                            .accessibilityIdentifier("candidateEdit\(index)")
                            Button("删除候选 \(index + 1)", role: .destructive) {
                                pendingDeletion = CandidateDeletion(
                                    groupID: group.id, revision: group.revision,
                                    candidateID: candidate.id, description: candidate.transactionDescription)
                                showsDeletion = true
                            }
                            .accessibilityIdentifier("candidateDelete\(index)")
                        }
                    }
                }
                if !group.isCompleted {
                    Section {
                        Button("添加候选") {
                            cancelConfirmations()
                            editingSession = CandidateEditingSession(
                                groupID: group.id, revision: group.revision, source: group.source,
                                draft: CandidateEditDraft(source: group.source), isNew: true)
                        }
                        .accessibilityIdentifier("candidateAdd")
                    }
                }
            } else if failed {
                Text("无法读取本机候选，原始记录未被改动。")
                Button("重试读取", action: load)
            }
        }
        .accessibilityIdentifier("candidateDetail")
        .navigationTitle(group?.isCompleted == true ? "处理结果" : "待确认候选")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Edits, deletions and additions are already persisted one by one, so leaving keeps them pending.
            if let group, !group.isCompleted {
                ToolbarItem(placement: .cancellationAction) {
                    Button("保存并退出") { cancelConfirmations(); dismiss() }
                        .accessibilityIdentifier("candidateSaveAndExit")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("批准", action: prepareApproval)
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("candidateApprove")
                }
            } else {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { cancelConfirmations(); dismiss() }
                }
            }
        }
        .sheet(item: $editingSession, onDismiss: load) { session in
            CandidateEditorView(session: session)
        }
        .alert("确认处理这组候选？", isPresented: $showsApproval, presenting: pendingApproval) { request in
            Button("继续检查", role: .cancel) { pendingApproval = nil }
                .accessibilityIdentifier("candidateCancelApproval")
            Button(request.count == 0 ? "确认无需入账" : "确认批准 \(request.count) 笔") {
                approve(request)
            }
            .accessibilityIdentifier("candidateConfirmApproval")
        } message: { request in
            Text(request.count == 0
                 ? "确认本条原文无需生成交易？处理结果会保存到本机，不会创建零金额交易。"
                 : "请确认已逐笔核对全部 \(request.count) 笔候选。批准成功后才会创建正式交易，并更新账户余额与个人收支。")
        }
        .alert("删除这笔候选？", isPresented: $showsDeletion, presenting: pendingDeletion) { request in
            Button("取消", role: .cancel) { pendingDeletion = nil }
            Button("删除候选", role: .destructive) { remove(request) }
                .accessibilityIdentifier("candidateConfirmDelete")
        } message: { request in
            Text("将删除“\(request.description)”。原文和其他候选会保留，不影响正式账本。")
        }
        .alert("整组疑问已解决？", isPresented: $showsGroupResolution) {
            Button("继续检查", role: .cancel) { resolutionRevision = nil }
            Button("确认已解决", action: resolveGroup)
                .accessibilityIdentifier("candidateConfirmResolveGroup")
        } message: {
            Text("请先核对原文并补齐遗漏候选、删除错误项或修正内容。确认后仍须单独批准整组，逐笔未解决的问题仍会阻止入账。")
        }
        .alert("无法完成操作", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "请重新读取后重试。") }
        .onAppear(perform: load)
        .onDisappear(perform: cancelConfirmations)
        .onChange(of: scenePhase) { _, phase in
            cancelConfirmations()
            if phase == .active && editingSession == nil { load() }
        }
    }

    @ViewBuilder
    private func candidateDetails(_ candidate: ParsedTransactionCandidate) -> some View {
        Text(verbatim: candidate.transactionDescription)
        LabeledContent("日期", value: candidate.transactionDate.map {
            RawEntryHistoryPresentation.timestampText($0).components(separatedBy: " ")[0]
        } ?? "待补充")
        LabeledContent("实际个人收支 SGD", value: amount(candidate.actualAmountCents))
        LabeledContent("类型／用途", value: candidate.type.map { LedgerPresentation.typeName($0) } ?? "待确认")
        LabeledContent("分类", value: candidate.category?.displayName ?? "未指定／不适用")
        LabeledContent("支付方式", value: paymentText(candidate.paymentMethod))
        if candidate.movements.isEmpty { Text("无 SGD 账户变化建议").foregroundStyle(.secondary) }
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

    private func amount(_ cents: Int64?) -> String {
        guard let cents else { return "待补充" }
        return (cents > 0 ? "+" : "") + SGDAmount.formatted(cents)
    }

    private func paymentText(_ method: PaymentMethod?) -> String {
        switch method {
        case .rmb: "人民币支付"
        case .sgdAccount: "SGD 账户"
        case nil: "未指定账户"
        }
    }

    private func load() {
        do {
            group = try PendingCandidateReader.load(sourceID: sourceID, in: modelContext.container)
            aiSummary = group.flatMap { store.summary(for: $0) }
            accountNames = Dictionary(try AccountStore.load(in: modelContext.container).map { ($0.id, $0.draft.name) },
                                      uniquingKeysWith: { first, _ in first })
            failed = group == nil
        } catch {
            group = nil
            aiSummary = nil
            failed = true
        }
    }

    private func prepareApproval() {
        guard let group else { return }
        do {
            pendingApproval = try store.prepareApproval(groupID: group.id, expectedRevision: group.revision,
                                                       in: modelContext.container)
            showsApproval = true
        } catch { errorMessage = error.localizedDescription; load() }
    }

    private func approve(_ request: CandidateApprovalRequest) {
        guard pendingApproval?.id == request.id else { return }
        pendingApproval = nil
        do { _ = try store.approve(request, in: modelContext.container) }
        catch { errorMessage = error.localizedDescription }
        load()
    }

    private func remove(_ request: CandidateDeletion) {
        guard pendingDeletion?.candidateID == request.candidateID else { return }
        pendingDeletion = nil
        do {
            try store.removeCandidate(groupID: request.groupID, expectedRevision: request.revision,
                                      candidateID: request.candidateID, in: modelContext.container)
        } catch { errorMessage = error.localizedDescription }
        load()
    }

    private func resolveGroup() {
        guard let group, let revision = resolutionRevision else { return }
        resolutionRevision = nil
        do {
            try store.resolveGroupAmbiguities(groupID: group.id, expectedRevision: revision, in: modelContext.container)
        } catch { errorMessage = error.localizedDescription }
        load()
    }

    private func cancelConfirmations() {
        showsApproval = false
        pendingApproval = nil
        showsDeletion = false
        pendingDeletion = nil
        showsGroupResolution = false
        resolutionRevision = nil
    }
}

struct CandidateEditingSession: Identifiable {
    let id = UUID()
    let groupID: UUID
    let revision: Int
    let source: RawEntrySourceSnapshot
    let draft: CandidateEditDraft
    let isNew: Bool
}

private struct CandidateDeletion {
    let groupID: UUID
    let revision: Int
    let candidateID: UUID
    let description: String
}
