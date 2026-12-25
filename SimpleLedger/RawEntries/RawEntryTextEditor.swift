import Foundation
import SwiftData

/// 3.8：修改一条未转录原文的文字。只换文字：同一条记录，编号、记录时间和所在地不变；
/// 转录失败的记录改完后变回普通的未转录。不调用 AI，也不开始转录。
/// 保存前重新核对：正在转录、待确认、已入账、已删除或文字已变的记录一律不改。
@MainActor
enum RawEntryTextEditor {
    static func canSave(_ text: String, original: String) -> Bool {
        !isBlank(text) && text != original
    }

    static func save(_ text: String, for source: RawEntrySourceSnapshot, in container: ModelContainer,
                     now: Date = .now, persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        guard !isBlank(text) else { throw RawEntrySaveError.emptyInput }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let id = source.id
        do {
            let entries = try context.fetch(FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == id }))
            guard let entry = entries.first, RawEntrySourceSnapshot(entry) == source,
                  try OtherAIImport.isUntranscribed(entry, in: context) else {
                throw RawEntryManualPostingError.sourceChanged
            }
            entry.replaceText(text, now: now)
            try persist(context)
        } catch let error as RawEntryManualPostingError {
            throw error
        } catch {
            context.rollback()
            throw RawEntrySaveError.persistenceFailed
        }
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
