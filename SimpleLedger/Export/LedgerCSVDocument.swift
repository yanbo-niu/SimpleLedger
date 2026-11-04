import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// A fixed export snapshot. FileDocument may serialize off the main actor;
/// it receives bytes only and never reads or mutates the ledger.
nonisolated struct LedgerCSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
