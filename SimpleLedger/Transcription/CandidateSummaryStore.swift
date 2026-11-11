import Foundation

/// Temporary "AI 理解" text for pending candidate groups, keyed by group UUID.
/// A separate best-effort file: no SwiftData schema change, never part of the
/// ledger, export or approval evidence. Missing or damaged data shows nothing.
struct CandidateSummaryStore {
    let url: URL

    static let shared = CandidateSummaryStore(
        url: URL.applicationSupportDirectory.appendingPathComponent("CandidateSummaries/summaries.json"))

    func summary(for groupID: UUID) -> String? {
        load()[groupID.uuidString]
    }

    func save(_ summary: String?, for groupID: UUID) {
        guard let text = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
        var values = load()
        values[groupID.uuidString] = text
        write(values)
    }

    func remove(_ groupID: UUID) {
        var values = load()
        guard values.removeValue(forKey: groupID.uuidString) != nil else { return }
        write(values)
    }

    private func load() -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return values
    }

    private func write(_ values: [String: String]) {
        do {
            if values.isEmpty {
                try? FileManager.default.removeItem(at: url)
                return
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(values).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Explanatory text only; failure never affects candidates or the ledger.
        }
    }
}
