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
    /// Each account line's currency; a transfer's two ends may differ (按原文自己填的兑换).
    @State private var lineCurrencies: [UUID: String] = [:]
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
                             : "已确认入账，共 \(group.postedTransactionIDs.count) 笔。")
                            .accessibilityIdentifier("candidateCompletion")
                        Text("此处保留入账时的内容。如需修改或删除交易，请前往账本。")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("候选已保存到本机，尚未入账，不计入余额或支出。")
                        Text("请逐笔核对，可编辑、删除错误项或添加遗漏项，最后确认整组入账。")
                            .foregroundStyle(.secondary)
                        Text("账户建议由 AI 根据内容和支付习惯推断，确认前可修改。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("共 \(group.candidates.count) 笔候选")
                        .accessibilityIdentifier("candidateCount")
                }
                Section("原文") {
                    Text(verbatim: group.source.originalText).textSelection(.enabled)
                    // 3.3: the friendly time; the exact one stays for VoiceOver.
                    Text(RawEntryHistoryPresentation.friendlyTimeText(group.source.createdAt))
                        .font(.caption).monospacedDigit()
                        .accessibilityValue(RawEntryHistoryPresentation.timestampText(group.source.createdAt))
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
                            Text(verbatim: AppText.display(reason))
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
                    Section(group.isCompleted ? "入账时的第 \(index + 1) 笔" : "候选 \(index + 1) · 尚未入账") {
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
                Text("无法读取本机候选，原文未被改动。")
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
                    Button("确认", action: prepareApproval)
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
            Button(request.count == 0 ? "确认无需入账" : "确认入账 \(request.count) 笔") {
                approve(request)
            }
            .accessibilityIdentifier("candidateConfirmApproval")
        } message: { request in
            Text(request.count == 0
                 ? "确认本条原文无需生成交易？处理结果会保存到本机，不会创建零金额交易。"
                 : "请确认已逐笔核对全部 \(request.count) 笔候选。确认入账后才会生成交易，并更新账户余额与个人收支。")
        }
        .alert("删除这笔候选？", isPresented: $showsDeletion, presenting: pendingDeletion) { request in
            Button("取消", role: .cancel) { pendingDeletion = nil }
            Button("删除候选", role: .destructive) { remove(request) }
                .accessibilityIdentifier("candidateConfirmDelete")
        } message: { request in
            Text("将删除“\(request.description)”。原文和其他候选会保留，不影响账本。")
        }
        .alert("整组疑问已解决？", isPresented: $showsGroupResolution) {
            Button("继续检查", role: .cancel) { resolutionRevision = nil }
            Button("确认已解决", action: resolveGroup)
                .accessibilityIdentifier("candidateConfirmResolveGroup")
        } message: {
            Text("请先核对原文并补齐遗漏候选、删除错误项或修正内容。确认后仍需单独确认整组入账；逐笔未解决的问题仍会阻止入账。")
        }
        .alert("无法完成操作", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? String(localized: "请重新读取后重试。")) }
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
        } ?? String(localized: "待补充"))
        let code = candidate.currency ?? CurrencyTable.legacyCode
        LabeledContent("实际个人收支", value: amount(candidate.actualAmountCents, code))
        LabeledContent("类型／用途", value: candidate.type.map { LedgerPresentation.typeName($0) } ?? String(localized: "待确认"))
        LabeledContent("分类", value: candidate.category?.localizedName ?? String(localized: "未指定／不适用"))
        LabeledContent("支付方式", value: paymentText(candidate.paymentMethod, hasCurrency: candidate.currency != nil))
        if candidate.movements.isEmpty {
            Text(candidate.currency == nil ? "无 SGD 账户变化建议" : "无账户变化建议").foregroundStyle(.secondary)
        }
        ForEach(Array(candidate.movements.enumerated()), id: \.offset) { index, movement in
            // 3.0 candidates name accounts and carry their currencies (提示词 1.0:
            // a 兑换／转账's receiving end may differ); pre-3.0 rows are SGD lines.
            LabeledContent(movement.accountID.flatMap { accountNames[$0] } ?? String(localized: "账户待补充或已不可用"),
                           value: amount(movement.deltaCents, candidate.currency != nil
                                         ? CandidatePresentation.currency(of: candidate, movement: index)
                                         : candidate.type == .internalTransfer
                                         ? movement.accountID.flatMap { lineCurrencies[$0] } ?? code : code))
        }
        if let merchant = candidate.merchantOrLocation { LabeledContent("商家／地点", value: merchant) }
        if let notes = candidate.notes { LabeledContent("备注", value: notes) }
        Text("原文依据：\(candidate.sourceExcerpt)").font(.caption)
        ForEach(Array(candidate.ambiguities.enumerated()), id: \.offset) { _, reason in
            Text("待补充／核对：\(AppText.display(reason))").foregroundStyle(.secondary)
        }
    }

    private func amount(_ cents: Int64?, _ currency: String) -> String {
        guard let cents else { return String(localized: "待补充") }
        return Money.displaySigned(cents, currency: currency)
    }

    private func paymentText(_ method: PaymentMethod?, hasCurrency: Bool) -> String {
        switch method {
        case .rmb: String(localized: "人民币支付")
        case .sgdAccount: hasCurrency ? String(localized: "账户") : String(localized: "SGD 账户")
        case nil: String(localized: "未指定账户")
        }
    }

    private func load() {
        do {
            group = try PendingCandidateReader.load(sourceID: sourceID, in: modelContext.container)
            aiSummary = group.flatMap { store.summary(for: $0) }
            accountNames = try AccountStore.names(in: modelContext.container)
            lineCurrencies = try AccountStore.currencies(in: modelContext.container)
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
