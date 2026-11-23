import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0 adjustment (2026-11-22): optional cash account names and the shared
/// amount input filter.
@MainActor
struct Release30InputTests {
    private func container() throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: SchemaV2.schema, isStoredInMemoryOnly: true,
                                               cloudKitDatabase: .none)
        return try StoreUpgrader.openContainer(configuration)
    }

    private func draft(_ type: SGDAccountType, name: String = "") throws -> AccountDraft {
        var draft = AccountDraft()
        try draft.setType(type)
        draft.name = name
        return draft
    }

    // MARK: Cash account names

    @Test func emptyCashNamesBecomeNumberedCash() throws {
        let store = try container()
        _ = try AccountSaver().save(draft(.cash), in: store)
        _ = try AccountSaver().save(draft(.cash, name: "  "), in: store)
        _ = try AccountSaver().save(draft(.cash), in: store)
        _ = try AccountSaver().save(draft(.cash, name: "钱包"), in: store)
        #expect(try AccountStore.groups(in: store).map(\.name).sorted() == ["现金", "现金 2", "现金 3", "钱包"])
    }

    @Test func otherTypesStillNeedAName() throws {
        let store = try container()
        for type in [SGDAccountType.bank, .transportCard, .other] {
            #expect(throws: AccountError.missingName) { try AccountSaver().save(draft(type), in: store) }
        }
        #expect(try AccountStore.groups(in: store).isEmpty)
    }

    @Test func editingACashAccountWithAnEmptyNameKeepsItsOwnSlot() throws {
        let store = try container()
        let first = try #require(try AccountSaver().save(draft(.cash), in: store))
        var edit = try #require(try accountDraft(first, in: store))
        edit.name = ""
        _ = try AccountSaver().save(edit, groupID: first, in: store)
        #expect(try AccountStore.groups(in: store).map(\.name) == ["现金"])
        #expect(AccountSaver.defaultCashName(taken: ["现金", "现金 2", "现金 4"]) == "现金 3")
    }

    // MARK: Amount input filter

    @Test func filterKeepsDigitsAndOnePoint() {
        #expect(AmountInputFilter.sanitize("12a.3b4") == "12.34")
        #expect(AmountInputFilter.sanitize("1.2.3") == "1.23")
        #expect(AmountInputFilter.sanitize("5.678") == "5.67")
        #expect(AmountInputFilter.sanitize("-5") == "5")
        #expect(AmountInputFilter.sanitize("SGD 1,226.50") == "1226.50")
        #expect(AmountInputFilter.sanitize("１２．５") == "12.5")
        #expect(AmountInputFilter.sanitize("abc") == "")
        #expect(AmountInputFilter.sanitize("12.") == "12.")
    }

    @Test func filterReadsADecimalComma() {
        let german = Locale(identifier: "de_DE")
        let singapore = Locale(identifier: "zh_Hans_SG")
        #expect(AmountInputFilter.sanitize("12,5", locale: german) == "12.5")
        #expect(AmountInputFilter.sanitize("1,234", locale: german) == "1.23")
        #expect(AmountInputFilter.sanitize("12,5", locale: singapore) == "12.5")
        #expect(AmountInputFilter.sanitize("1,234", locale: singapore) == "1234")
        #expect(AmountInputFilter.sanitize("1.234,56", locale: german) == "1234.56")
        #expect(AmountInputFilter.sanitize("1,234,567", locale: singapore) == "1234567")
    }

    @Test func receivedAmountKeepsFollowingWhenTheSentFieldDropsACharacter() {
        var draft = ExchangeDraft(currency: "SGD")
        draft.setFromAmount("1")
        draft.setFromAmount("1x") // typed; the field cleans it back to "1"
        #expect(draft.to.amountText == "1")
        draft.setFromAmount("1")
        draft.setFromAmount("15")
        #expect(draft.toFollowsFrom && draft.to.amountText == "15")
    }

    @Test func signedFieldsKeepOneLeadingSign() throws {
        #expect(AmountInputFilter.sanitize("-20.00", allowsSign: true) == "-20.00")
        #expect(AmountInputFilter.sanitize("+3", allowsSign: true) == "+3")
        #expect(AmountInputFilter.sanitize("--3", allowsSign: true) == "-3")
        #expect(AmountInputFilter.sanitize("-", allowsSign: true) == "-")
        #expect(AmountInputFilter.sanitize("5-", allowsSign: true) == "5")
        #expect(try Money.parseSigned(AmountInputFilter.sanitize("-1,226.5x", allowsSign: true)) == -122_650)
    }
}
