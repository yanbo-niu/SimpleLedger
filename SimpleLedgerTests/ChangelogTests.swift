import Foundation
import Testing
@testable import SimpleLedger

/// Version shown in Settings comes from Info.plist and matches the newest changelog entry.
struct ChangelogTests {
    @Test func versionComesFromInfoPlistAndMatchesNewestEntry() {
        let plistVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        #expect(AppVersion.current == plistVersion)
        #expect(AppVersion.current == ChangelogData.entries.first?.version)
    }

    @Test func entriesRunFromNewestDownTo1_0WithoutGapsOrEmptyNotes() {
        let versions = ChangelogData.entries.map(\.version)
        #expect(versions.last == "1.0")
        #expect(Set(versions).count == versions.count)
        let minors = versions.map { version -> Int? in
            let parts = version.split(separator: ".")
            guard parts.count == 2, parts[0] == "1" else { return nil }
            return Int(parts[1])
        }
        #expect(!minors.contains(nil))
        let numbers = minors.compactMap { $0 }
        #expect(numbers == Array((0..<numbers.count).reversed()))
        #expect(ChangelogData.entries.allSatisfy { !$0.notes.isEmpty && !$0.date.isEmpty })
    }
}
