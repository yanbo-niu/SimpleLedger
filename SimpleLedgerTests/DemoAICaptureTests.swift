import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Demo video (2026-12-09, 用户要求): sends the demo sentence ONCE to a real
/// provider and saves the model's raw response to `Demo/config/ai-capture.json`;
/// the demo recording replays it (no network while recording). Skipped unless
/// a key is supplied, so normal runs never touch the network. Run through
/// `scripts/capture_demo_ai.sh` (the key never goes in the repo or the file).
@MainActor
struct DemoAICaptureTests {
    nonisolated private static let environment = ProcessInfo.processInfo.environment

    private final class KeyStore: APIKeyStore {
        let key: String
        init(_ key: String) { self.key = key }
        func containsKey() throws -> Bool { true }
        func readKey() throws -> String? { key }
        func saveKey(_ key: String) throws {}
        func deleteKey() throws {}
    }

    @MainActor
    private final class LastBody { var data = Data() }

    @Test(.enabled(if: environment["SL_DEMO_KEY"] != nil))
    func captureDemoSentence() async throws {
        let env = Self.environment.filter { !$0.value.isEmpty }
        let provider = try #require(AIProvider(rawValue: env["SL_DEMO_PROVIDER"] ?? "openai"))
        let model = env["SL_DEMO_MODEL"] ?? provider.defaultModel
        let text = try #require(env["SL_DEMO_TEXT"])
        let output = try #require(env["SL_DEMO_OUTPUT"])
        let defaults = try #require(UserDefaults(suiteName: "DemoAICapture-\(UUID().uuidString)"))
        if let region = env["SL_DEMO_REGION"] { defaults.set(region, forKey: provider.regionPreferenceKey) }
        if let base = env["SL_DEMO_BASE_URL"] { defaults.set(base, forKey: AIProvider.customBaseURLPreferenceKey) }

        // The same accounts the demo store has, read the way the transcriber reads them.
        let container = try StoreUpgrader.openContainer(
            ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        try DemoRecordingSupport.seedSampleData(in: container, includeRecords: false)
        let accounts = try AccountStore.groups(in: container).map(ParsingAccount.init)

        let last = LastBody()
        let parser = AITransactionParser(
            keyStore: KeyStore(try #require(env["SL_DEMO_KEY"])),
            transport: { request in
                let configuration = AITransactionParser.sessionConfiguration()
                configuration.timeoutIntervalForRequest = request.timeoutInterval
                configuration.timeoutIntervalForResource = request.timeoutInterval + 60
                let session = URLSession(configuration: configuration)
                defer { session.invalidateAndCancel() }
                let (data, response) = try await session.data(for: request)
                last.data = data
                return (data, response)
            },
            defaults: defaults)
        let now = Date()
        let source = RawEntrySourceSnapshot(id: UUID(), originalText: text, createdAt: now, location: "SG")
        // Fails here (nothing written) if the model's answer does not pass the app's checks.
        let group = try await parser.parse(source: source, accounts: accounts, modelID: model, provider: provider)
        #expect(!group.candidates.isEmpty)

        let capture = DemoRecordingSupport.Capture(
            provider: provider.rawValue, model: model, capturedAt: now, text: text,
            sourceDay: DemoRecordingSupport.dayString(now),
            accounts: accounts.map { .init(id: $0.id, name: $0.name) },
            responseBody: String(decoding: last.data, as: UTF8.self))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(capture).write(to: URL(fileURLWithPath: output), options: .atomic)

        for candidate in group.candidates {
            let account = candidate.movements.first?.accountID.flatMap { id in accounts.first { $0.id == id }?.name }
            print("DEMO CAPTURE: \(candidate.type?.rawValue ?? "-") \(candidate.currency ?? "-") "
                  + "\(candidate.actualAmountCents.map { Money.formatted($0) } ?? "?") "
                  + "\(candidate.category?.rawValue ?? "-") \(account ?? "no account")")
        }
    }
}
