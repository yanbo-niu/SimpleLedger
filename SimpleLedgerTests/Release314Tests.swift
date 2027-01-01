import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// v3.14：滑动回复、给某人钱／外币消费的提示词、外币往来只放兑换、默认聊天界面。
@MainActor
struct Release314Tests {
    // MARK: Swipe to reply

    @Test func aSwipeRepliesOnlyPastTheThreshold() {
        #expect(ChatSwipe.offset(for: 30) == 30 && ChatSwipe.offset(for: -30) == -30)
        #expect(!ChatSwipe.isPast(55) && ChatSwipe.isPast(56) && ChatSwipe.isPast(-56))
        #expect(ChatSwipe.offset(for: 1_000) == 84 && ChatSwipe.offset(for: -1_000) == -84)
        #expect(ChatSwipe.isSideways(CGPoint(x: -300, y: 100)))
        #expect(!ChatSwipe.isSideways(CGPoint(x: 100, y: 100)) && !ChatSwipe.isSideways(.zero))
    }

    // MARK: 给某人钱 / 代付

    @Test func bothPromptsSayWhenMoneyForAPersonIsSpending() {
        let app = ParsingContract.baseInstructions
        #expect(ParsingContract.promptVersion == "1.6" && app.contains("\nR8 给某人钱："))
        #expect(app.contains("人名、“给”“转给”本身绝不代表代付"))
        #expect(!app.contains("收到别人转来的不属于自己收入的钱"))
        #expect(app.contains("只有把自己的钱换成另一种币种才是换汇"))
        let other = OtherAIPrompt.text(notes: [], allNoteIDs: [], accounts: [])
        for rule in ["A person's name, \"给\" or \"转给\" alone never means fund_out", "(\"小明给了我20\")",
                     "write two rows: fund_out for what I paid, fund_in for what came back",
                     "Buying something is always an expense", "Never ask whether money given to"] {
            #expect(other.contains(rule), "\(rule)")
        }
    }

    // MARK: 外币往来

    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private func account(_ name: String, _ type: SGDAccountType, _ currency: String, in store: ModelContainer) throws -> UUID {
        var draft = AccountDraft(defaultCurrency: currency)
        draft.name = name
        try draft.setType(type)
        if type == .bank { draft.setPrimary(currency) }
        draft.setBalanceText("1000", for: draft.lines[0].id)
        return try #require(try AccountSaver().save(draft, in: store))
    }

    private func line(_ group: UUID, in store: ModelContainer) throws -> UUID {
        let found = try #require(try AccountStore.groups(in: store).first { $0.id == group })
        return try #require(found.lines.first).id
    }

    private func exchange(_ from: UUID, _ amount: String, _ to: UUID, _ received: String?, _ currency: String,
                          in store: ModelContainer) throws -> UUID {
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = from
        draft.to.groupID = to
        draft.setToCurrency(currency)
        if !amount.isEmpty { draft.setFromAmount(amount) }
        if let received { draft.setToAmount(received) }
        return try #require(try ExchangeSaver().save(draft, in: store))
    }

    @Test func foreignSpendingIsNoExchangeButIsCountedAndWaitsWithinReach() throws {
        let store = try container()
        let wechat = try line(try account("微信", .other, "CNY", in: store), in: store)
        func spend(_ charge: String) throws -> UUID {
            var draft = ManualTransactionDraft()
            draft.currency = "MYR"
            draft.amountText = "30"
            draft.description = "午饭"
            draft.category = .meal
            draft.accountSelection = .cardCharge(wechat)
            draft.chargeCurrency = "CNY"
            draft.actualChargeText = charge
            return try #require(try ManualTransactionSaver().save(draft, in: store))
        }
        let full = try spend("48.50"), waiting = try spend("")
        #expect(try ForeignActivityReader.exchanges(in: store).isEmpty)
        #expect(ForeignActivityReader.pendingCount(in: store, exchangesOnly: true) == 0)
        let context = ModelContext(store)
        let records = try context.fetch(FetchDescriptor<LedgerTransaction>())
        #expect(records.filter(\.isAwaitingCharge).map(\.id) == [waiting])
        // Both are spending of the currency they were priced in, filled in or not.
        for id in [full, waiting] {
            let record = try #require(records.first { $0.id == id })
            #expect(record.type == .personalExpense && record.currencyCode == "MYR")
            #expect(try record.readFinancials().actualAmountCents == -3_000)
        }
        #expect(try FinancialLedgerReader.load(in: store).balances[wechat] == 100_000 - 4_850)
        // The classic interface keeps its page as it was.
        #expect(try ForeignActivityReader.load(in: store).map(\.id).contains(waiting))
    }

    @Test func exchangesListOnlyOwnMoneyChangedIntoAnotherCurrency() throws {
        let store = try container()
        let dbs = try account("DBS", .bank, "SGD", in: store)
        let cash = try account("现金", .cash, "SGD", in: store)
        let atOnce = try exchange(dbs, "100", cash, "330", "MYR", in: store)
        let waiting = try exchange(dbs, "", cash, "10000", "JPY", in: store)
        _ = try exchange(dbs, "50", cash, nil, "SGD", in: store)
        let items = try ForeignActivityReader.exchanges(in: store)
        #expect(Set(items.map(\.id)) == [atOnce, waiting])
        let done = try #require(items.first { $0.id == atOnce })
        #expect(!done.isAwaiting && done.amountCents == 10_000 && done.currency == "SGD")
        #expect(done.chargeCents == 33_000 && done.chargeCurrency == "MYR" && !done.chargeIsFrom)
        #expect(done.otherAccountName == "DBS" && done.chargeAccountName == "现金")
        #expect(items.first { $0.id == waiting }?.isAwaiting == true)
        #expect(ForeignActivityReader.pendingCount(in: store, exchangesOnly: true) == 1)
    }

    // MARK: 更新日志

    @Test func changelogDatesHaveAYearOnlyInTheFoldedList() {
        #expect(ChangelogView.dayText("2026-12-09") == "12月9日")
        #expect(ChangelogView.dayText("2026-12-09", pattern: "yyyy年M月d日") == "2026年12月9日")
    }

    // MARK: 默认聊天界面

    @Test func aSavedClassicChoiceMovesToTheChatOnceOnly() throws {
        let defaults = try #require(UserDefaults(suiteName: "interface-\(UUID())"))
        defaults.set("classic", forKey: "interface.style")
        #expect(InterfaceSettings(defaults: defaults).style == .beta)
        #expect(defaults.bool(forKey: "interface.chatDefaultApplied"))
        #expect(defaults.string(forKey: "interface.style") == "beta")
        // Chosen again afterwards: kept.
        InterfaceSettings(defaults: defaults).style = .classic
        #expect(InterfaceSettings(defaults: defaults).style == .classic)
    }
}
