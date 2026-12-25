import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.8：修改未转录的原文；「其他 AI」旧结果不会记到改过的原文上。
@MainActor
struct Release38Tests {
    private let savedAt = Date(timeIntervalSince1970: 1_795_000_000)

    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private func memo(_ text: String, status: RawEntryStatus = .notTranscribed, error: String? = nil,
                      in store: ModelContainer) throws -> RawEntrySourceSnapshot {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text, createdAt: savedAt, status: status, errorMessage: error)
        entry.locationCodeRaw = "JP"
        context.insert(entry)
        try context.save()
        return RawEntrySourceSnapshot(entry)
    }

    private func entries(_ store: ModelContainer) throws -> [RawEntry] {
        try ModelContext(store).fetch(FetchDescriptor<RawEntry>())
    }

    private func promptID(_ source: RawEntrySourceSnapshot, in store: ModelContainer) throws -> String {
        let entry = try #require(try entries(store).first { $0.id == source.id })
        return OtherAINoteID.make(for: entry.id, text: entry.originalText, among: try entries(store).map(\.id))
    }

    private func paste(_ rows: [String], in store: ModelContainer) throws -> OtherAIImport.Result {
        let csv = (["source_id,type,amount,content"] + rows).joined(separator: "\n")
        guard case let .done(result) = try OtherAIImport.run(csv, in: store) else {
            throw ParsingError.invalidCandidate
        }
        return result
    }

    @Test func editingChangesOnlyTheTextOfTheSameNote() throws {
        let store = try container()
        let source = try memo("午饭 58", in: store)
        try RawEntryTextEditor.save("午饭 5.8", for: source, in: store)
        let all = try entries(store)
        #expect(all.count == 1)
        let entry = try #require(all.first)
        #expect(entry.id == source.id && entry.originalText == "午饭 5.8")
        #expect(entry.createdAt == savedAt && entry.locationCodeRaw == "JP")
        #expect(entry.status == .notTranscribed && entry.transcriptionAttemptID == nil)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingCandidateGroup>()) == 0)
    }

    @Test func aFailedNoteBecomesAnOrdinaryUntranscribedOne() throws {
        let store = try container()
        let source = try memo("午饭 58", status: .failed, error: "旧错误", in: store)
        try RawEntryTextEditor.save("午饭 5.8", for: source, in: store)
        let record = try #require(try RawEntryHistoryReader.load(in: store).first)
        #expect(record.status == .notTranscribed && record.errorMessage == nil)
        #expect(record.canTranscribe && record.filter == .untranscribed)
    }

    @Test func blankOrUnchangedTextCannotBeSaved() throws {
        let store = try container()
        let source = try memo("午饭 5.8", in: store)
        #expect(!RawEntryTextEditor.canSave(" \n", original: "午饭 5.8"))
        #expect(!RawEntryTextEditor.canSave("午饭 5.8", original: "午饭 5.8"))
        #expect(throws: RawEntrySaveError.self) { try RawEntryTextEditor.save(" \n", for: source, in: store) }
        #expect(try entries(store).first?.originalText == "午饭 5.8")
    }

    @Test func notesBeingConvertedOrAlreadyHandledAreNotChanged() throws {
        for status in [RawEntryStatus.processing, .needsReview, .succeeded] {
            let store = try container()
            let source = try memo("午饭 58", status: status, in: store)
            #expect(throws: RawEntryManualPostingError.self) {
                try RawEntryTextEditor.save("午饭 5.8", for: source, in: store)
            }
            #expect(try entries(store).first?.originalText == "午饭 58")
        }
        // Moved to 待确认 by a paste while the editor was open.
        let store = try container()
        let source = try memo("午饭 58", in: store)
        #expect(try paste(["\(try promptID(source, in: store)),expense,58,午饭"], in: store).addedRows == 1)
        #expect(throws: RawEntryManualPostingError.self) {
            try RawEntryTextEditor.save("午饭 5.8", for: source, in: store)
        }
    }

    @Test func aFailedSaveKeepsTheOldText() throws {
        let store = try container()
        let source = try memo("午饭 58", in: store)
        #expect(throws: RawEntrySaveError.self) {
            try RawEntryTextEditor.save("午饭 5.8", for: source, in: store) { _ in throw CocoaError(.fileWriteUnknown) }
        }
        #expect(try entries(store).first?.originalText == "午饭 58")
    }

    @Test func inAppTranscriptionSendsTheEditedText() async throws {
        let store = try container()
        let source = try memo("午饭 58", in: store)
        try RawEntryTextEditor.save("午饭 5.8", for: source, in: store)
        var sent: [String] = []
        let transcriber = RawEntryTranscriber(parse: { source, _, _ in
            sent.append(source.originalText)
            throw ParsingError.networkUnavailable
        }, modelID: { AIProvider.saved().defaultModel })
        await transcriber.transcribe(ids: [source.id], in: store)
        #expect(sent == ["午饭 5.8"])
    }

    // MARK: 其他 AI

    @Test func thePromptIDCarriesACheckOfTheText() throws {
        let id = UUID()
        let old = OtherAINoteID.make(for: id, text: "午饭 58", among: [id])
        let new = OtherAINoteID.make(for: id, text: "午饭 5.8", among: [id])
        #expect(old != new)
        #expect(OtherAINoteID.code(in: "[\(old)]") == OtherAINoteID.code(in: new))
        #expect(OtherAINoteID.textCheck(in: new) == OtherAINoteID.textCheck(for: "午饭 5.8"))
        #expect(OtherAINoteID.textCheck(in: "N3F9A2C") == nil)
        #expect(OtherAINoteID.code(in: "N3F9A2C-") == nil)
        let prompt = OtherAIPrompt.text(notes: [.init(id: id, text: "午饭 5.8", createdAt: savedAt, location: nil)],
                                        allNoteIDs: [id], accounts: [])
        #expect(prompt.contains("[\(new)]") && prompt.contains("午饭 5.8"))
    }

    @Test func anAnswerToTheOldTextIsSkippedAndOthersAreAdded() throws {
        let store = try container()
        let edited = try memo("午饭 58", in: store)
        let other = try memo("奶茶 5.2", in: store)
        let oldRow = "\(try promptID(edited, in: store)),expense,58,午饭"
        try RawEntryTextEditor.save("午饭 5.8", for: edited, in: store)

        let result = try paste([oldRow, "\(try promptID(other, in: store)),expense,5.2,奶茶"], in: store)
        #expect(result.addedRows == 1 && result.transcribedNotes == 1 && result.editedNotes == 1)
        #expect(result.problems == [.init(row: 1, note: "午饭 5.8", reason: .noteEdited)])
        #expect(try entries(store).first { $0.id == edited.id }?.status == .notTranscribed)
        #expect(OtherAITranscription.problemReport(result)?.components(separatedBy: "\n").count == 2)

        // Copied again after the edit: accepted.
        let again = try paste(["\(try promptID(edited, in: store)),expense,5.8,午饭"], in: store)
        #expect(again.addedRows == 1 && again.editedNotes == 0)
    }

    @Test func anIDWithoutACheckIsStillAccepted() throws {
        let store = try container()
        let source = try memo("午饭 5.8", in: store)
        let result = try paste(["\(OtherAINoteID.make(for: source.id, among: [source.id])),expense,5.8,午饭"], in: store)
        #expect(result.addedRows == 1)
    }
}
