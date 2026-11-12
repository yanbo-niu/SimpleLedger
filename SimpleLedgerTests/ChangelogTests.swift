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
        let parsed = versions.map { version -> (Int, Int)? in
            let parts = version.split(separator: ".")
            guard parts.count == 2, let major = Int(parts[0]), let minor = Int(parts[1]) else { return nil }
            return (major, minor)
        }
        #expect(!parsed.contains { $0 == nil })
        let numbers = parsed.compactMap { $0 }
        // Within a major series minors count down by one without gaps; a new
        // major (only when the user calls a release major) starts at .0 directly
        // above the previous series' newest entry.
        for (newer, older) in zip(numbers, numbers.dropFirst()) {
            if newer.0 == older.0 {
                #expect(newer.1 == older.1 + 1)
            } else {
                #expect(newer.0 == older.0 + 1 && newer.1 == 0)
            }
        }
        #expect(numbers.last.map { $0 == (1, 0) } == true)
        #expect(ChangelogData.entries.allSatisfy { !$0.notes.isEmpty && !$0.date.isEmpty })
    }
}
