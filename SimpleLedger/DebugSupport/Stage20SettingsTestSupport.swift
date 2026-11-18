#if DEBUG
import Foundation

/// Settings UI tests never reach a real AI service: the connection test
/// always reports "no network".
struct Stage20OfflineConnectionTester: OpenAIConnectionTesting {
    func testConnection(apiKey: String, modelID: String, provider: AIProvider) async throws {
        throw OpenAIConnectionError.networkUnavailable
    }
}
#endif
