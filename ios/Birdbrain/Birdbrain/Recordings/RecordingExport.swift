import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A recording's "Export WAV" (the web app's recording page, #196): the raw 16-bit WAV as saved, through the share
/// sheet (Save to Files, AirDrop, Messages, Mail…).
nonisolated enum RecordingExport {
    static let button = "Export WAV"

    /// The web app's file name: `name.replace(/[^\w.-]+/g, '_') + '.wav'` (JavaScript's `\w` is ASCII only).
    static func fileName(_ name: String) -> String {
        name.replacingOccurrences(of: "[^A-Za-z0-9_.-]+", with: "_", options: .regularExpression) + ".wav"
    }

    /// A copy under the readable name in a fresh temporary folder: the stored file is named by its id.
    static func copy(_ url: URL, named name: String, to folder: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let dir = folder.appendingPathComponent("Export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(fileName(name))
        try FileManager.default.copyItem(at: url, to: dest)
        return dest
    }
}

/// What the share sheet gets: the WAV under the recording's name.
nonisolated struct RecordingFile: Transferable {
    let url: URL
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .wav) { file in
            SentTransferredFile(try RecordingExport.copy(file.url, named: file.name))
        }
        .suggestedFileName { RecordingExport.fileName($0.name) }
    }
}
