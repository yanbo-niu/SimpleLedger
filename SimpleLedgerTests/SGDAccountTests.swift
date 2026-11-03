import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct SGDAccountTests {
    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self])
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    @Test func newAccountPersistsDefaultsWithoutCreatingFinancialRecords() throws {
        let store = try container()
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        #expect(try writer.fetchCount(FetchDescriptor<SGDAccount>()) == 0)
        let account = SGDAccount(name: "日常银行卡", type: .bank)
        let id = account.id
        writer.insert(account)
        try writer.save()

        let reader = ModelContext(store)
        let saved = try #require(try reader.fetch(FetchDescriptor<SGDAccount>()).first)
        #expect(saved.id == id)
        #expect(saved.name == "日常银行卡")
        #expect(saved.type == .bank)
        #expect(saved.aliases.isEmpty)
        #expect(saved.initialBalanceCents == 0)
        #expect(saved.currencyCode == "SGD")
        #expect(try reader.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<RawEntry>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<Item>()) == 0)
    }

    @Test func multipleAccountsOfEveryTypeKeepIndependentIDsEvenWithMatchingNames() throws {
        let store = try container()
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let types: [SGDAccountType] = [.bank, .bank, .cash, .transportCard, .other]
        var ids: [UUID] = []
        for (index, type) in types.enumerated() {
            let account = SGDAccount(name: "我的账户", type: type,
                                     aliases: ["常用"], initialBalanceCents: Int64(index))
            ids.append(account.id)
            writer.insert(account)
        }
        try writer.save()
        let saved = try ModelContext(store).fetch(FetchDescriptor<SGDAccount>())
        #expect(saved.count == types.count)
        #expect(Set(ids).count == types.count)
        #expect(Set(saved.map(\.id)) == Set(ids))
        for index in types.indices {
            let account = try #require(saved.first { $0.id == ids[index] })
            #expect(account.type == types[index])
            #expect(account.name == "我的账户")
            #expect(account.aliases == ["常用"])
            #expect(account.initialBalanceCents == Int64(index))
        }
        #expect(Set(SGDAccountType.allCases) == Set([.bank, .cash, .transportCard, .other]))
    }

    @Test func repeatedStableIDDoesNotCreateAnotherAccount() throws {
        let store = try container()
        let id = UUID()
        for _ in 0..<2 {
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            writer.insert(SGDAccount(id: id, name: "交通卡", type: .transportCard,
                                     aliases: ["通勤卡"], initialBalanceCents: 580))
            try writer.save()
        }
        let saved = try ModelContext(store).fetch(FetchDescriptor<SGDAccount>())
        #expect(saved.count == 1)
        #expect(saved.first?.id == id)
        #expect(saved.first?.initialBalanceCents == 580)
    }

    @Test func exactSignedBalancesNamesAndAliasesSurviveReopeningAndRenaming() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("accounts.store")
        let balances: [Int64] = [0, 1, 580, -580, 9_007_199_254_740_993, Int64.max, Int64.min]
        let ids = balances.map { _ in UUID() }
        try autoreleasepool {
            let store = try container(at: url)
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            for index in balances.indices {
                writer.insert(SGDAccount(
                    id: ids[index], name: "银行账户 \(index) 💳", type: .bank,
                    aliases: index == 0 ? [] : ["工资卡 \(index)", "日常卡\n备用"],
                    initialBalanceCents: balances[index]
                ))
            }
            try writer.save()
        }
        try autoreleasepool {
            let store = try container(at: url)
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            let saved = try writer.fetch(FetchDescriptor<SGDAccount>())
            #expect(saved.count == balances.count)
            for index in balances.indices {
                let account = try #require(saved.first { $0.id == ids[index] })
                #expect(account.name == "银行账户 \(index) 💳")
                #expect(account.type == .bank)
                #expect(account.currencyCode == "SGD")
                #expect(account.aliases == (index == 0 ? [] : ["工资卡 \(index)", "日常卡\n备用"]))
                #expect(account.initialBalanceCents == balances[index])
            }
            let renamed = try #require(saved.first { $0.id == ids[1] })
            renamed.name = "新账户名称"
            renamed.aliases = ["新别名", "工资卡"]
            try writer.save()
        }
        try autoreleasepool {
            let store = try container(at: url)
            let reader = ModelContext(store)
            let saved = try reader.fetch(FetchDescriptor<SGDAccount>())
            #expect(saved.count == ids.count)
            for index in balances.indices {
                let account = try #require(saved.first { $0.id == ids[index] })
                #expect(account.initialBalanceCents == balances[index])
                #expect(account.name == (index == 1 ? "新账户名称" : "银行账户 \(index) 💳"))
                #expect(account.aliases == (index == 1 ? ["新别名", "工资卡"]
                    : (index == 0 ? [] : ["工资卡 \(index)", "日常卡\n备用"])))
            }
            #expect(try reader.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
            #expect(try reader.fetchCount(FetchDescriptor<RawEntry>()) == 0)
        }
    }
}
