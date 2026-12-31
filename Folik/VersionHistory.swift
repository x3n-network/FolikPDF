import PDFKit

struct DocumentVersion: Identifiable {
    let id: UUID
    let date: Date
    let size: Int
    fileprivate let url: URL
    var name: String? = nil
}

@MainActor
struct VersionHistory {
    let root: URL
    private let manager = FileManager.default
    private let maxBytes = 32 * 1024 * 1024

    init(directory: URL) {
        let documents = URL.documentsDirectory.resolvingSymlinksInPath()
        let base = directory.resolvingSymlinksInPath().path == documents.path ? URL.applicationSupportDirectory : directory
        root = base.appendingPathComponent(".folik-versions", isDirectory: true)
    }

    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    func clear(_ id: UUID) throws {
        do { try manager.removeItem(at: folder(id)) }
        catch CocoaError.fileNoSuchFile { }
    }

    private func entries(_ id: UUID) throws -> [DocumentVersion] {
        let directory = folder(id)
        guard manager.fileExists(atPath: directory.path) else { return [] }
        let urls = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return try urls.compactMap { url -> DocumentVersion? in
            guard url.pathExtension == "pdf", let key = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
            guard info.isRegularFile == true, let date = info.contentModificationDate, let size = info.fileSize else { return nil }
            let name = try? String(contentsOf: url.appendingPathExtension("label"), encoding: .utf8)
            return DocumentVersion(id: key, date: date, size: size, url: url, name: name)
        }.sorted { $0.date > $1.date }
    }

    // A filename can be reused outside the app even if organization still has the old UUID.
    private func stamp(_ item: LibraryDocument) throws -> Data {
        let attributes = try manager.attributesOfItem(atPath: item.url.path)
        guard let inode = attributes[.systemFileNumber] as? NSNumber,
              let date = attributes[.modificationDate] as? Date else { throw CocoaError(.fileReadUnknown) }
        return Data("\(inode)-\(date.timeIntervalSince1970)".utf8)
    }

    func versions(_ item: LibraryDocument) throws -> [DocumentVersion] {
        let all = try entries(item.id)
        guard !all.isEmpty else { return [] }
        let marker = folder(item.id).appendingPathComponent(".owner")
        guard try Data(contentsOf: marker) == stamp(item) else {
            try clear(item.id)
            return []
        }
        return all
    }

    func remove(_ id: UUID, from item: LibraryDocument) throws {
        guard let version = try versions(item).first(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        try discard(version.url)
    }

    private func discard(_ url: URL) throws {
        let label = url.appendingPathExtension("label")
        if manager.fileExists(atPath: label.path) { try manager.removeItem(at: label) }
        try manager.removeItem(at: url)
    }

    func renameSnapshot(_ id: UUID, of item: LibraryDocument, to name: String) throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 80 else { throw CocoaError(.fileWriteInvalidFileName) }
        guard let version = try versions(item).first(where: { $0.id == id }), version.name != nil else {
            throw CocoaError(.fileNoSuchFile)
        }
        try Data(title.utf8).write(to: version.url.appendingPathExtension("label"), options: [.atomic, .completeFileProtection])
    }

    func snapshot(_ item: LibraryDocument, name: String) throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let index = item.url.deletingLastPathComponent().appendingPathComponent(".folik-library.json")
        guard !title.isEmpty, title.count <= 80,
              try LibraryOrganization.load(from: index)[item.url.lastPathComponent]?.documentID == item.id else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let previous = try versions(item)
        let owner = try stamp(item)
        guard let url = try capture(item, previous: previous, now: Date(), manual: true) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        do {
            guard try stamp(item) == owner else { throw CocoaError(.fileReadUnknown) }
            try Data(title.utf8).write(to: url.appendingPathExtension("label"), options: [.atomic, .completeFileProtection])
            try trim(item)
        } catch {
            try? discard(url)
            throw error
        }
    }

    private func trim(_ item: LibraryDocument) throws {
        var total = 0
        for (index, version) in try entries(item.id).enumerated() {
            total += version.size
            if index >= 5 || total > 2 * maxBytes { try discard(version.url) }
        }
    }

    func data(_ id: UUID, from item: LibraryDocument) throws -> Data {
        guard let version = try versions(item).first(where: { $0.id == id }), version.size <= maxBytes else { throw CocoaError(.fileNoSuchFile) }
        let bytes = try Data(contentsOf: version.url)
        guard let pdf = PDFDocument(data: bytes), !pdf.isEncrypted, pdf.pageCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
        return bytes
    }

    private func capture(_ item: LibraryDocument, previous: [DocumentVersion], now: Date, manual: Bool = false) throws -> URL? {
        if !manual, let latest = previous.first, now.timeIntervalSince(latest.date) < 60 { return nil }
        guard let size = try item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes else { return nil }
        let bytes = try Data(contentsOf: item.url, options: .mappedIfSafe)
        guard bytes.count <= maxBytes, let pdf = PDFDocument(data: bytes), !pdf.isEncrypted, pdf.pageCount > 0 else { return nil }
        if !manual, let latest = previous.first, latest.size == bytes.count, try Data(contentsOf: latest.url) == bytes { return nil }
        try manager.createDirectory(at: folder(item.id), withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var location = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try location.setResourceValues(values)
        if previous.isEmpty {
            try stamp(item).write(to: folder(item.id).appendingPathComponent(".owner"), options: [.atomic, .completeFileProtection])
        }
        let target = folder(item.id).appendingPathComponent(UUID().uuidString + ".pdf")
        try bytes.write(to: target, options: [.atomic, .completeFileProtection])
        return target
    }

    // Only library edits participate. Redaction and password tools create separate outputs.
    func save(_ item: LibraryDocument, encrypted: Bool, now: Date = Date(), write: () throws -> Void) throws {
        let index = item.url.deletingLastPathComponent().appendingPathComponent(".folik-library.json")
        guard let records = try? LibraryOrganization.load(from: index), records[item.url.lastPathComponent]?.documentID == item.id else {
            return try write()
        }
        if encrypted {
            try clear(item.id)
            return try write()
        }
        guard let previous = try? versions(item) else { return try write() }
        let added = try? capture(item, previous: previous, now: now)
        do { try write() } catch {
            if let added { try? manager.removeItem(at: added) }
            throw error
        }
        guard added != nil || !previous.isEmpty else { return }
        do {
            try stamp(item).write(to: folder(item.id).appendingPathComponent(".owner"), options: [.atomic, .completeFileProtection])
            if added != nil {
                try trim(item)
            }
        } catch { try? clear(item.id) }
    }
}
