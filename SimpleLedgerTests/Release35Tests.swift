import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.5（2026-12-22 全面检查）：每个修复一项测试，修复前失败、修复后通过。
@MainActor
struct Release35Tests {
    private let created = Date(timeIntervalSince1970: 1_797_000_000)
    private let curry = "吃咖喱饭花了8新币 但是是用微信付的款 付了41.33元人民币"

    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    /// `currencies`: the first is the primary (or only) currency; each starts at 500.00.
    private func account(_ name: String, _ type: SGDAccountType, _ currencies: [String],
                         in store: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft(defaultCurrency: currencies[0])
        draft.name = name
        try draft.setType(type)
        if type == .bank { draft.setPrimary(currencies[0]) }
        for code in currencies.dropFirst() { draft.addLine(code) }
        for line in draft.lines { draft.setBalanceText("500", for: line.id) }
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func line(_ group: AccountGroupSnapshot, _ currency: String) throws -> UUID {
        try #require(group.lines.first { $0.currency == currency }?.id)
    }

    private func balance(_ line: UUID, in store: ModelContainer) throws -> Int64? {
        try FinancialLedgerReader.load(in: store).balances[line]
    }

    private func memo(_ text: String, in store: ModelContainer) throws -> RawEntrySourceSnapshot {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text, createdAt: created)
        entry.locationCodeRaw = "SG"
        context.insert(entry)
        try context.save()
        return RawEntrySourceSnapshot(entry)
    }

    private func transactions(_ store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
    }

    // MARK: 其他 AI, two amounts in two currencies

    /// Pastes one answer row for one note and returns the 待确认 candidate.
    private func paste(_ row: String, note text: String, in store: ModelContainer) throws
        -> (source: RawEntrySourceSnapshot, candidate: ParsedTransactionCandidate) {
        let source = try memo(text, in: store)
        let csv = OtherAICSVColumn.header + "\n" + OtherAINoteID.make(for: source.id, among: [source.id]) + "," + row
        guard case let .done(result) = try OtherAIImport.run(csv, in: store) else {
            Issue.record("expected a readable CSV")
            throw CancellationError()
        }
        #expect(result.addedRows == 1)
        let group = try #require(try PendingCandidateReader.load(sourceID: source.id, in: store))
        return (source, try #require(group.candidates.first))
    }

    private func confirm(_ source: RawEntrySourceSnapshot, in store: ModelContainer) throws -> LedgerTransaction {
        let controller = PendingReviewController()
        controller.load(sourceIDs: [source.id], in: store)
        let group = try #require(controller.group(for: source.id))
        #expect(group.blockReason == nil)
        #expect(controller.confirm(group, in: store))
        return try #require(try transactions(store).first { $0.sourceRawEntryID == source.id })
    }

    @Test func otherAIFillsTheActualChargeWhenTheNoteStatesIt() throws {
        let store = try container()
        let wechat = try account("微信", .other, ["CNY"], in: store)
        let (source, candidate) = try paste("expense,8,SGD,正餐,微信,,41.33,CNY,,咖喱饭,,", note: curry, in: store)
        #expect(candidate.currency == "SGD" && candidate.actualAmountCents == -800)
        #expect(candidate.secondCurrency == "CNY" && candidate.ambiguities.isEmpty)
        #expect(candidate.movements == [ParsedAccountMovement(accountID: wechat.id, deltaCents: -4_133)])
        let posted = try confirm(source, in: store)
        #expect(!posted.isAwaitingAmount && posted.currencyCode == "SGD")
        #expect(try balance(line(wechat, "CNY"), in: store) == 50_000 - 4_133)
        #expect(ForeignActivityReader.pendingCount(in: store) == 0)
    }

    @Test func otherAIWithoutTheChargeStillWaits() throws {
        let store = try container()
        let wechat = try account("微信", .other, ["CNY"], in: store)
        let (source, candidate) = try paste("expense,8,SGD,正餐,微信,,,,,咖喱饭,,", note: "咖喱饭8新币 微信付的", in: store)
        #expect(candidate.secondCurrency == "CNY" && candidate.movements.first?.deltaCents == nil)
        #expect(try confirm(source, in: store).isAwaitingAmount)
        #expect(try balance(line(wechat, "CNY"), in: store) == 50_000)
    }

    /// `to_*` repeated in the same currency must not turn into a charge or change the amount.
    @Test func otherAISameCurrencyChargeIsIgnored() throws {
        let store = try container()
        let dbs = try account("DBS", .bank, ["SGD"], in: store)
        let (_, candidate) = try paste("expense,8,SGD,正餐,DBS,,7,SGD,,咖喱饭,,", note: "咖喱饭8新币 DBS", in: store)
        #expect(candidate.secondCurrency == nil && candidate.actualAmountCents == -800)
        #expect(candidate.movements == [ParsedAccountMovement(accountID: dbs.id, deltaCents: -800)])
    }

    @Test func otherAIPromptSaysWhereTheActualChargeGoes() {
        let id = UUID()
        let note = OtherAIPrompt.Note(id: id, text: curry, createdAt: created, location: "SG")
        let text = OtherAIPrompt.text(notes: [note], allNoteIDs: [id], accounts: [], location: "SG")
        #expect(text.contains("to_amount = 41.33, to_currency = CNY"))
    }
}
