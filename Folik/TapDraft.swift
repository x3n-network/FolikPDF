import Foundation
import CryptoKit

struct TapDraft: Codable, Equatable {
    let fields: [FormFieldSuggestion]
    let answers: [UUID: TapAnswer]
    let dates: [UUID: Date]
    let position: Int
    var pageOverride: Int? = nil
}

struct TapDraftStore {
    private struct Record: Codable {
        let fingerprint: Data
        let draft: TapDraft
    }
    private let fingerprint: Data
    private let id: UUID
    private static var folder: URL { URL.applicationSupportDirectory.appending(path: "TapDrafts") }
    private static func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString) }

    init(_ item: LibraryDocument) throws {
        id = item.id
        fingerprint = Data(SHA256.hash(data: try Data(contentsOf: item.url, options: .mappedIfSafe)))
    }

    func restore() throws -> TapDraft? {
        let url = Self.file(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: url))
        guard record.fingerprint == fingerprint else { return nil }
        return record.draft
    }

    func save(_ draft: TapDraft) throws {
        if draft.answers.isEmpty { try Self.clear(id); return }
        var folder = Self.folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let bytes = try JSONEncoder().encode(Record(fingerprint: fingerprint, draft: draft))
        try bytes.write(to: Self.file(id), options: [.atomic, .completeFileProtection])
    }

    static func clear(_ id: UUID) throws {
        let file = file(id)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}
