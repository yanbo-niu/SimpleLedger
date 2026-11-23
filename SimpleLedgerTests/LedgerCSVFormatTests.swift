import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0 stage 5: one CSV column definition for export and import, documented
/// in `Design/UI-3.0-MultiCurrency/CSV_FORMAT_3.0.md`.
@MainActor
struct LedgerCSVFormatTests {
    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV2.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private func account(_ name: String, _ type: SGDAccountType, _ lines: [String: String],
                         in store: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft()
        draft.name = name
        try draft.setType(type)
        for code in lines.keys.sorted() where code != "SGD" { draft.addLine(code) }
        if lines["SGD"] == nil, type != .bank { draft.removeLine(draft.lines[0].id) }
        for line in draft.lines { draft.setBalanceText(lines[line.currency] ?? "0", for: line.id) }
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func export(_ store: ModelContainer) throws -> (LedgerCSVSnapshot, [[String: String]]) {
        let snapshot = try LedgerCSVExporter.generate(in: store, startDate: .now, endDate: .now)
        let rows = try LedgerCSVFormat.rows(snapshot.data)
        let header = try #require(rows.first)
        return (snapshot, rows.dropFirst().map { Dictionary(uniqueKeysWithValues: zip(header, $0)) })
    }

    @Test func theDocumentListsExactlyTheColumnsInOrder() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Design/UI-3.0-MultiCurrency/CSV_FORMAT_3.0.md")
        let text = try String(contentsOf: url, encoding: .utf8)
        let documented = text.split(separator: "\n").compactMap { line -> String? in
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count >= 3, Int(cells[0]) != nil else { return nil }
            return cells[1]
        }
        #expect(documented == LedgerCSVFormat.headers)
        #expect(text.contains("共 \(LedgerCSVColumn.allCases.count) 列"))
        for code in CurrencyTable.all.map(\.code) { #expect(text.contains(code)) }
    }

    @Test func rowsReadQuotesCommasAndLineBreaksInsideFields() throws {
        let data = Data("\u{FEFF}\"a\",\"b\"\r\n\"x,1\",\"第一行\r\n第二行 \"\"引号\"\"\"\r\n,2\r\n".utf8)
        #expect(try LedgerCSVFormat.rows(data) == [["a", "b"], ["x,1", "第一行\r\n第二行 \"引号\""], ["", "2"]])
        #expect(throws: LedgerCSVFormatError.unterminatedQuote) { try LedgerCSVFormat.rows(Data("\"open".utf8)) }
    }

    @Test func foreignCardSpendShowsCurrencyLocationChargeAndWaiting() throws {
        let store = try container()
        let card = try account("DBS", .bank, ["SGD": "100"], in: store)
        var spend = ManualTransactionDraft()
        spend.currency = "JPY"
        spend.location = "JP"
        spend.amountText = "1480"
        spend.description = "拉面"
        spend.accountSelection = .cardCharge(card.lines[0].id)
        spend.chargeCurrency = "SGD"
        _ = try #require(try ManualTransactionSaver().save(spend, in: store))
        var (_, rows) = try export(store)
        var row = try #require(rows.first)
        #expect(row["币种"] == "JPY" && row["所在地"] == "日本" && row["实际个人收支"] == "-1480.00")
        #expect(row["待补充状态"] == "待补充" && row["实际扣款"] == "" && row["实际扣款币种"] == "SGD")
        #expect(row["账户1"] == "")

        let saved = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first)
        var edit = ManualTransactionDraft(transaction: saved)
        edit.actualChargeText = "13.20"
        #expect(try TransactionEditor().update(id: saved.id, draft: edit, in: store))
        (_, rows) = try export(store)
        row = try #require(rows.first)
        #expect(row["待补充状态"] == "已补充" && row["实际扣款"] == "13.20")
        #expect(row["账户1"] == "DBS" && row["账户1币种"] == "SGD" && row["账户1变化"] == "-13.20")
    }

    @Test func exchangeShowsBothEndsInTheirOwnCurrency() throws {
        let store = try container()
        let card = try account("DBS", .bank, ["SGD": "500"], in: store)
        let cash = try account("现金", .cash, ["SGD": "0"], in: store)
        var draft = ExchangeDraft(currency: "SGD")
        draft.from.groupID = card.id
        draft.to.groupID = cash.id
        draft.setToCurrency("JPY")
        draft.setFromAmount("170")
        _ = try #require(try ExchangeSaver().save(draft, in: store))
        let (snapshot, rows) = try export(store)
        let row = try #require(rows.first)
        #expect(row["资金往来用途"] == "兑换／转账")
        #expect(row["从账户"] == "DBS" && row["从金额"] == "170.00" && row["从币种"] == "SGD")
        #expect(row["到账户"] == "现金" && row["到金额"] == "" && row["到币种"] == "JPY")
        #expect(row["待补充状态"] == "待补充")
        #expect(try LedgerCSVFormat.rows(snapshot.data).first == LedgerCSVFormat.headers)
    }

    @Test func deletionAfterExportRefusesAFileWhoseRowsDoNotMatch() throws {
        let store = try container()
        var spend = ManualTransactionDraft()
        spend.amountText = "5"
        spend.description = "咖啡"
        _ = try #require(try ManualTransactionSaver().save(spend, in: store))
        let snapshot = try LedgerCSVExporter.generate(in: store, startDate: .now, endDate: .now)
        let broken = LedgerCSVSnapshot(data: Data(String(decoding: snapshot.data, as: UTF8.self)
                                                    .components(separatedBy: "\r\n").prefix(1)
                                                    .joined(separator: "\r\n").utf8),
                                       transactionIDs: snapshot.transactionIDs,
                                       deletionVersions: snapshot.deletionVersions,
                                       excludedTransactionIDs: [], protectedTextCellCount: 0,
                                       filename: snapshot.filename, interval: snapshot.interval)
        let session = ExportDeletionSession(snapshot: broken)
        session.exportCompleted()
        session.setFileSavedConfirmed(true)
        #expect(throws: ExportDeletionError.self) { _ = try session.prepareDeletion(in: store) }
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
    }
}
