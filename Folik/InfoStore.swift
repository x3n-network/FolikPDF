import Foundation

struct InfoProfile: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var answers: [String: String]
}

struct InfoBook: Codable, Equatable {
    private(set) var profiles: [InfoProfile]
    var selected: UUID

    init(answers: [String: String] = [:]) {
        let profile = InfoProfile(id: UUID(), name: "Personal", answers: answers)
        profiles = [profile]
        selected = profile.id
    }

    private var index: Int { profiles.firstIndex { $0.id == selected } ?? 0 }
    var current: InfoProfile {
        get { profiles[index] }
        set { profiles[index] = newValue }
    }

    mutating func add() {
        var number = profiles.count + 1
        while profiles.contains(where: { $0.name == "Profile \(number)" }) { number += 1 }
        let profile = InfoProfile(id: UUID(), name: "Profile \(number)", answers: [:])
        profiles.append(profile)
        selected = profile.id
    }

    mutating func deleteCurrent() {
        profiles.remove(at: index)
        if let first = profiles.first { selected = first.id } else { self = InfoBook() }
    }

    var valid: Bool {
        let names = profiles.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return profiles.contains { $0.id == selected } && Set(profiles.map(\.id)).count == profiles.count
            && !names.contains("") && Set(names).count == profiles.count
    }
}

struct InfoStore {
    let file: URL

    static var local: InfoStore {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-test-fixture") {
            return InfoStore(file: URL.temporaryDirectory.appendingPathComponent("info-\(ProcessInfo.processInfo.processIdentifier).json"))
        }
        #endif
        return InfoStore(file: URL.applicationSupportDirectory.appendingPathComponent("PersonalInfo/answers.json"))
    }

    func load() throws -> InfoBook {
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { return InfoBook() }
        let decoder = JSONDecoder()
        if let book = try? decoder.decode(InfoBook.self, from: data) {
            guard book.valid else { throw CocoaError(.fileReadCorruptFile) }
            return book
        }
        let migrated = InfoBook(answers: try decoder.decode([String: String].self, from: data))
        try save(migrated)
        return migrated
    }

    func save(_ book: InfoBook) throws {
        guard book.valid else { throw CocoaError(.fileWriteInvalidFileName) }
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if directory.lastPathComponent == "PersonalInfo" {
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
        }
        try JSONEncoder().encode(book).write(to: file, options: [.atomic, .completeFileProtection])
    }
}
