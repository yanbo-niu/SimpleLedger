import SwiftUI

/// The pages the ledger opens besides a record and a category.
enum LedgerBetaPage: Hashable { case awaiting, foreign }

/// 账本 of the chat interface (`Design/UI-Ledger-2027-01`): the totals, the
/// categories as tiles and 外币往来. Everything shown was calculated by the caller.
struct LedgerBetaSections: View {
    let summaries: CurrencySummaries
    /// "12月27日"
    let dateText: String
    let foreignPending: Int
    /// Purchases of all dates whose actual charge is not filled in yet.
    let awaitingCharges: Int
    /// The currency the categories are shown in.
    let currency: String
    @Binding var showsAll: Bool
    let chooseCurrency: (String) -> Void
    let openPage: (LedgerBetaPage) -> Void
    let openCategory: (_ total: FinancialCategoryTotal, _ income: Bool) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// More spending categories than this wait behind "全部 N 类".
    static let shownCategories = 4

    private struct Tile: Identifiable {
        let total: FinancialCategoryTotal
        let isIncome: Bool
        var id: String { (isIncome ? "summaryIncomeCategory-" : "summaryExpenseCategory-") + total.id }
    }

    var body: some View {
        totals.ledgerRow(top: 18, bottom: 20)
        let summary = summaries.summary(for: currency)
        let expenses = Self.largestFirst(summary?.expenseCategories ?? [])
        let incomes = Self.largestFirst(summary?.incomeCategories ?? [])
        if !expenses.isEmpty || !incomes.isEmpty {
            categoryHeader(count: expenses.count).ledgerRow()
            tiles((showsAll ? expenses : Array(expenses.prefix(Self.shownCategories))).map { Tile(total: $0, isIncome: false) }
                + incomes.map { Tile(total: $0, isIncome: true) })
                .ledgerRow()
        }
        foreign.ledgerRow(top: 8)
    }

    static func largestFirst(_ totals: [FinancialCategoryTotal]) -> [FinancialCategoryTotal] {
        // Equal amounts keep the fixed order of the categories.
        totals.enumerated()
            .sorted { $0.element.amountCents == $1.element.amountCents ? $0.offset < $1.offset
                : $0.element.amountCents > $1.element.amountCents }
            .map(\.element)
    }

    // MARK: Totals

    private var totals: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("个人支出").accessibilityIdentifier("summaryPeriodTitle")
                    Spacer(minLength: 12)
                    Text(verbatim: dateText).accessibilityIdentifier("summaryRangeText")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("个人支出").accessibilityIdentifier("summaryPeriodTitle")
                    Text(verbatim: dateText).accessibilityIdentifier("summaryRangeText")
                }
            }
            .chatFont(14).foregroundStyle(ChatStyle.note)
            .padding(.bottom, 2)
            let expenses = summaries.expenses
            ForEach(Array(expenses.dropLast().enumerated()), id: \.element.currency) { index, entry in
                total(entry.currency, entry.summary.expenseCents, isFirst: index == 0)
            }
            withAwaiting {
                if let last = expenses.last {
                    total(last.currency, last.summary.expenseCents, isFirst: expenses.count == 1)
                } else {
                    Text("暂无支出").chatFont(24, .medium).foregroundStyle(ChatStyle.note)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("summaryExpenseEmpty")
                }
            }
            incomes.padding(.top, 10)
            if !summaries.excludedTransactionIDs.isEmpty {
                Text("本期另有 \(summaries.excludedTransactionIDs.count) 笔待核对的交易未计入。")
                    .chatFont(13).foregroundStyle(ChatStyle.note)
                    .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func total(_ code: String, _ cents: Int64, isFirst: Bool) -> some View {
        LedgerAmount(currency: code, number: Money.grouped(cents, currency: code), size: isFirst ? 48 : 24,
                     weight: isFirst ? .semibold : .medium, codeSize: isFirst ? 16 : 13)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("个人支出")
            .accessibilityValue(Money.display(cents, currency: code))
            .accessibilityIdentifier("summaryExpense-" + code)
    }

    /// "N 笔待补充 ›" beside the last total, or under it where there is no room.
    @ViewBuilder
    private func withAwaiting(@ViewBuilder _ total: () -> some View) -> some View {
        let total = total()
        if awaitingCharges == 0 {
            total
        } else if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) { total; awaiting }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 12) {
                    total
                    Spacer(minLength: 0)
                    awaiting.padding(.bottom, -7)
                }
                VStack(alignment: .leading, spacing: 0) {
                    total
                    awaiting.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    private var awaiting: some View {
        Button { openPage(.awaiting) } label: {
            HStack(spacing: 6) {
                Text("\(awaitingCharges) 笔待补充").fixedSize()
                LedgerArrow(color: ChatStyle.danger)
            }
            .chatFont(14).foregroundStyle(ChatStyle.danger)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("待补充的消费，\(awaitingCharges) 笔")
        .accessibilityIdentifier("awaitingEntry")
    }

    private var incomes: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("个人收入")
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 4) {
                if summaries.incomes.isEmpty {
                    Text("暂无收入").accessibilityIdentifier("summaryIncomeEmpty")
                }
                ForEach(summaries.incomes, id: \.currency) { entry in
                    let cents = entry.summary.incomeCents
                    LedgerAmount(currency: entry.currency, number: (cents > 0 ? "+" : "") + Money.grouped(cents, currency: entry.currency),
                                 size: 18, color: cents > 0 ? ChatStyle.income : ChatStyle.text)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("个人收入")
                        .accessibilityValue(Money.displaySigned(cents, currency: entry.currency))
                        .accessibilityIdentifier("summaryIncome-" + entry.currency)
                }
            }
        }
        .chatFont(14).foregroundStyle(ChatStyle.note)
    }

    // MARK: Categories

    private func categoryHeader(count: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                categoryTitle(count: count)
                Spacer(minLength: 12)
                currencies.padding(.trailing, -4)
            }
            VStack(alignment: .leading, spacing: 0) {
                categoryTitle(count: count)
                ScrollView(.horizontal, showsIndicators: false) { currencies }
            }
        }
        .frame(minHeight: 44)
    }

    private func categoryTitle(count: Int) -> some View {
        HStack(spacing: 0) {
            Text(String(localized: "ledger.categories", defaultValue: "分类"))
                .chatFont(15, .semibold).foregroundStyle(ChatStyle.text)
                .accessibilityAddTraits(.isHeader)
            if count > Self.shownCategories {
                Button { withAnimation(.snappy) { showsAll.toggle() } } label: {
                    Group {
                        if showsAll { Text("收起") } else { Text("全部 \(count) 类") }
                    }
                    .chatFont(14).foregroundStyle(ChatStyle.note)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ledgerAllCategories")
            }
        }
        .fixedSize()
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private var currencies: some View {
        if summaries.currencies.count > 1 {
            HStack(spacing: 4) {
                ForEach(summaries.currencies, id: \.self) { code in
                    let isOn = code == currency
                    Button { chooseCurrency(code) } label: {
                        Text(verbatim: code).chatFont(13, .medium)
                            .foregroundStyle(isOn ? ChatStyle.chipOnText : ChatStyle.rangeText)
                            .fixedSize()
                            .padding(.horizontal, 11).padding(.vertical, 5)
                            .background(isOn ? ChatStyle.chipOn : .clear, in: Capsule())
                            .padding(.horizontal, 2)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityIdentifier("summaryCurrency-\(code)")
                }
            }
            .sensoryFeedback(.selection, trigger: currency)
        }
    }

    /// Two in a row; one alone takes the whole row.
    private func tiles(_ tiles: [Tile]) -> some View {
        let columns = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        let rows = stride(from: 0, to: tiles.count, by: columns).map { Array(tiles[$0..<min($0 + columns, tiles.count)]) }
        return VStack(spacing: 8) {
            ForEach(rows, id: \.first?.id) { row in
                HStack(spacing: 8) { ForEach(row) { tile($0) } }
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func tile(_ tile: Tile) -> some View {
        let name = tile.total.category?.localizedName ?? String(localized: "未分类")
        let cents = tile.total.amountCents
        let isIncome = tile.isIncome && cents > 0
        return Button { openCategory(tile.total, tile.isIncome) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).chatFont(14).foregroundStyle(ChatStyle.note).multilineTextAlignment(.leading)
                LedgerAmount(currency: currency, number: (isIncome ? "+" : "") + Money.grouped(cents, currency: currency), size: 18,
                             color: isIncome ? ChatStyle.income : ChatStyle.text)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 62, maxHeight: .infinity, alignment: .leading)
            .background(ChatStyle.tile, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(Money.display(cents, currency: currency))
        .accessibilityHint("查看该分类明细")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(tile.id)
    }

    // MARK: 外币往来

    private var foreign: some View {
        Button { openPage(.foreign) } label: {
            HStack(spacing: 6) {
                Text("外币往来").chatFont(15).foregroundStyle(ChatStyle.text)
                Spacer(minLength: 12)
                if foreignPending > 0 {
                    Text("\(foreignPending) 条待补充").chatFont(14).foregroundStyle(ChatStyle.note)
                }
                LedgerArrow(color: ChatStyle.arrow)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(ChatStyle.tile, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("foreignEntry")
    }
}
