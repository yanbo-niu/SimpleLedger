import Foundation
import Observation
import SwiftData

enum RawEntrySaveError: LocalizedError {
    case emptyInput
    case persistenceFailed

    var errorDescription: String? {
        switch self {
        case .emptyInput: String(localized: "请先输入要保存的记录。")
        case .persistenceFailed: String(localized: "保存失败，输入内容已保留，请重试。")
        }
    }
}

/// Owns the home draft and saves only original text. Synchronous main-actor
/// writes clear the draft after persistence, preventing queued taps from saving it twice.
@MainActor
@Observable
final class RawEntryRecorder {
    var input = "" {
        didSet {
            if input != oldValue { hasSavedEntry = false }
        }
    }
    private(set) var isSaving = false
    private(set) var hasSavedEntry = false
    private let persist: (ModelContext) throws -> Void

    var canSave: Bool {
        !isSaving && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    func save(in container: ModelContainer) throws -> UUID? {
        guard !isSaving else { return nil }
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RawEntrySaveError.emptyInput
        }
        isSaving = true
        defer { isSaving = false }
        let entry = RawEntry(originalText: input)
        // 3.0: transcription later uses the location of the moment of saving.
        entry.locationCodeRaw = LocationSettings().current
        let id = entry.id
        let context = ModelContext(container)
        context.autosaveEnabled = false
        context.insert(entry)
        do {
            try persist(context)
            input = ""
            hasSavedEntry = true
            return id
        } catch {
            context.rollback()
            throw RawEntrySaveError.persistenceFailed
        }
    }
}
