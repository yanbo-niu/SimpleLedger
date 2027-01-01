import SwiftData
import SwiftUI

/// 3.0 designs 07 and 12: 外币往来 with "最近补充 ｜ 待补充". Opens on 待补充
/// when anything awaits its amount, otherwise on 最近补充. Grouped by bank
/// card, exchanges in their own group. 最近补充 shows 20 at a time and loads
/// 20 more when scrolled to the end (用户确认). No badges, no overdue hints.
/// 3.14: in the chat interface only exchanges are here; purchases charged in
/// another currency are ordinary records of the ledger.
struct ForeignActivityView: View {
    enum Segment: Hashable { case recent, pending }

    @Environment(\.modelContext) private var modelContext
    @State private var items: [ForeignActivityItem] = []
    @State private var segment: Segment?
    @State private var recentLimit = Self.pageSize
    @State private var editingSpend: SpendItem?
    @State private var editingExchange: ExchangeItem?
    @State private var errorMessage: String?
    @State private var notice: String?
    @Environment(\.isBeta) private var isBeta

    static let pageSize = 20

    private struct SpendItem: Identifiable { let id: UUID; let draft: ManualTransactionDraft }
    private struct ExchangeItem: Identifiable { let id: UUID; let draft: ExchangeDraft }

    private var pending: [ForeignActivityItem] { items.filter(\.isAwaiting) }
    private var recent: [ForeignActivityItem] {
        // The chat interface reads them in the order of their dates.
        if isBeta { return items.filter { !$0.isAwaiting } }
        return items.filter { !$0.isAwaiting }
            .sorted { ($0.filledAt ?? .distantPast) > ($1.filledAt ?? .distantPast) }
    }

    var body: some View {
        PageList {
            if isBeta {
                Section {
                    BetaTabs(items: [.init(value: Segment.pending, title: String(localized: "待补充"), id: "foreignPending"),
                                     .init(value: .recent, title: String(localized: "已完成"), id: "foreignRecent")],
                             selection: Binding(get: { segment ?? .recent }, set: { segment = $0 }), isSpread: false)
                        .listRowSeparator(.hidden)
                        .betaRowSpacing(top: 0, bottom: 0)
                }
            } else { Section {
                Picker("显示", selection: Binding(get: { segment ?? .recent }, set: { segment = $0 })) {
                    Text("最近补充").tag(Segment.recent)
                    Text("待补充").tag(Segment.pending)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("foreignSegment")
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets()) }

            if segment == .pending {
                if pending.isEmpty {
                    emptySection(isBeta ? String(localized: "没有待补充的兑换。换钱时只填了一边金额，这笔会出现在这里。") : String(localized: "没有待补充的交易。用账户里没有的币种付款、还没填实际扣款时，这笔会出现在这里。"))
                }
                groupedSections(pending, footer: isBeta ? String(localized: "点一笔，补上另一边的金额。") : String(localized: "轻点一条打开编辑，补上实际扣款，也可以顺便修改日期、内容和支付方式。填好后这笔会自动移出这里。"))
            } else {
                let shown = Array(recent.prefix(recentLimit))
                if shown.isEmpty {
                    emptySection(isBeta ? String(localized: "还没有兑换记录。把一种币种换成另一种后，会出现在这里。") : String(localized: "还没有补过实际扣款的交易。补上实际扣款后，这笔会出现在这里。"))
                }
                groupedSections(shown, footer: isBeta ? String(localized: "这里只有把自己的钱换成另一种币种的记录。用外币买东西是普通支出，在账本里看。") : String(localized: "补上实际扣款的交易会出现在这里。没有待补充的时候，点进「外币往来」先看到的就是这一页。"))
                if recent.count > recentLimit {
                    Section {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .onAppear { recentLimit += Self.pageSize }
                            .accessibilityIdentifier("foreignLoadMore")
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle("外币往来")
        .navigationBarTitleDisplayMode(.large)
        .onAppear(perform: load)
        .sheet(item: $editingSpend, onDismiss: load) { item in
            ManualTransactionView(transactionID: item.id, draft: item.draft) { }
        }
        .sheet(item: $editingExchange, onDismiss: load) { item in
            TransferView(transactionID: item.id, draft: item.draft, onNotice: { notice = $0 })
        }
        .noticeToast($notice)
        .alert("无法打开", isPresented: Binding(get: { errorMessage != nil },
                                             set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    /// 3.3: an empty list still says what belongs here.
    private func emptySection(_ text: String) -> some View {
        Section {
            Text(text)
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("foreignEmpty")
        }
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private func groupedSections(_ list: [ForeignActivityItem], footer: String) -> some View {
        let keys = list.map(\.groupKey).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .sorted { a, b in
                // Card groups first, exchanges last (designs 07/12).
                (a == ForeignActivityReader.exchangeGroupKey ? 1 : 0) < (b == ForeignActivityReader.exchangeGroupKey ? 1 : 0)
            }
        ForEach(Array(keys.enumerated()), id: \.element) { index, key in
            let rows = list.filter { $0.groupKey == key }
            Section {
                ForEach(rows) { item in row(item) }
            } header: {
                if isBeta {
                    BetaSectionTitle(title: (rows.first?.groupTitle ?? "").replacingOccurrences(of: " · ", with: AppText.comma))
                } else {
                    Text(rows.first?.groupTitle ?? "")
                }
            } footer: {
                if index == keys.count - 1 { Text(footer).pageNote() }
            }
        }
    }

    private func row(_ item: ForeignActivityItem) -> some View {
        Button { open(item) } label: {
            if isBeta { betaRow(item) } else { HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: item.title).foregroundStyle(.primary).lineLimit(1)
                        Spacer(minLength: 8)
                        MoneyText(cents: item.amountCents, currency: item.currency, font: .body.weight(.semibold))
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(subtitle(item)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(chargeText(item)).lineLimit(1)
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle()) }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("foreignRow-\(item.id)")
    }

    private func betaRow(_ item: ForeignActivityItem) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.title).chatFont(17).foregroundStyle(ChatStyle.text)
                Text(verbatim: subtitle(item).replacingOccurrences(of: " · ", with: AppText.comma))
                    .chatFont(13).foregroundStyle(ChatStyle.note)
                Text(verbatim: chargeText(item)).chatFont(13)
                    .foregroundStyle(item.isAwaiting ? ChatStyle.danger : ChatStyle.text)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ChatAmount(currency: item.currency, number: Money.unsignedGrouped(item.amountCents, currency: item.currency), size: 18)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    private func subtitle(_ item: ForeignActivityItem) -> String {
        let day = TransactionDetailReader.format(item.date, "M月d日")
        switch item.kind {
        case .cardSpend: return [day, item.categoryName].compactMap { $0 }.joined(separator: " · ")
        case .exchange:
            let other = item.otherAccountName ?? ""
            return item.chargeIsFrom ? String(localized: "\(day) · 到 \(other)") : String(localized: "\(day) · 从 \(other)")
        }
    }

    private func chargeText(_ item: ForeignActivityItem) -> String {
        let amount = item.chargeCents.map { Money.display($0, currency: item.chargeCurrency) } ?? String(localized: "未补充")
        switch item.kind {
        case .cardSpend: return String(localized: "实际扣款 \(amount)")
        case .exchange:
            return item.chargeIsFrom ? String(localized: "从 \(item.chargeAccountName)扣款 \(amount)") : String(localized: "到 \(item.chargeAccountName)入账 \(amount)")
        }
    }

    private func open(_ item: ForeignActivityItem) {
        do {
            switch item.kind {
            case .cardSpend:
                editingSpend = SpendItem(id: item.id, draft: try LedgerReader.loadDraft(id: item.id, in: modelContext.container))
            case .exchange:
                guard let draft = try TransactionDetailReader.exchangeDraft(id: item.id, in: modelContext.container) else {
                    throw TransactionEditError.notFound
                }
                editingExchange = ExchangeItem(id: item.id, draft: draft)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func load() {
        items = (try? isBeta ? ForeignActivityReader.exchanges(in: modelContext.container)
            : ForeignActivityReader.load(in: modelContext.container)) ?? []
        if segment == nil { segment = pending.isEmpty ? .recent : .pending }
    }
}

/// The 外币往来 entry row used on the ledger, account and home pages: light
/// grey "N 条待补充" on the right, nothing when none (no badge).
struct ForeignActivityEntryRow: View {
    let pendingCount: Int
    @Environment(\.isBeta) private var isBeta

    var body: some View {
        NavigationLink {
            ForeignActivityView()
        } label: {
            HStack {
                Text("外币往来")
                Spacer()
                if pendingCount > 0 {
                    Text("\(pendingCount) 条待补充").font(isBeta ? .body : .subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("foreignEntry")
    }
}
