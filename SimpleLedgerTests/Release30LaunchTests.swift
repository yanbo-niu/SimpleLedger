import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.0 launch: the store opens under the splash; work that needs it waits.
@MainActor
struct Release30LaunchTests {
    private func memoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                               cloudKitDatabase: .none)
        return try ModelContainer(for: SchemaV3.schema, configurations: [configuration])
    }

    @Test func workWaitingForTheStoreRunsOnceItOpens() throws {
        let loader = StoreLoader()
        var delivered = 0
        loader.whenReady { _ in delivered += 1 }
        #expect(delivered == 0)
        let container = try memoryContainer()
        loader.load { container }
        #expect(delivered == 1)
        loader.whenReady { _ in delivered += 1 }
        #expect(delivered == 2)
    }

    @Test func storeOpensOnlyOnce() throws {
        let loader = StoreLoader()
        var opens = 0
        let container = try memoryContainer()
        loader.load { opens += 1; return container }
        loader.load { opens += 1; return container }
        #expect(opens == 1)
    }

    @Test func failedOpenDropsWaitingWorkAndReportsFailure() {
        struct Failure: Error {}
        let loader = StoreLoader()
        var delivered = 0
        loader.whenReady { _ in delivered += 1 }
        loader.load { throw Failure() }
        #expect(loader.isFailed)
        loader.whenReady { _ in delivered += 1 }
        #expect(delivered == 0)
    }

    @Test func launchStepWeightsAddUpToTheWholeWrite() {
        let total = StartupProgress.Step.allCases.reduce(0) { $0 + $1.weight }
        #expect(abs(total - 1) < 1e-9)
        #expect(StartupProgress.Step.allCases.contains(.storeOpened))
    }

    @Test func writingStartsAtTheFirstStroke() {
        #expect(WritingGlowView.firstStrokeFrame == 12)
        #expect(WritingGlowView.firstStrokeFrame < WritingGlowView.finalFrame)
    }
}
