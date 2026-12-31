import Foundation
import CryptoKit

nonisolated struct DuplicateScan: Sendable {
    var duplicateIndices: Set<Int> = []
    var groups: [[URL]] = []
    var incomplete = false

    // Narrow candidates by length, then stream the content. Never store fingerprints.
    static func check(existing: [URL], incoming: [URL]) throws -> Self {
        var result = Self()
        var buckets: [Int: [(URL, Int?)]] = [:]
        let known = Set(existing.map(\.standardizedFileURL))
        let inputs = existing.map { ($0, nil as Int?) } + incoming.enumerated().compactMap { index, url in
            known.contains(url.standardizedFileURL) ? nil : (url, Optional(index))
        }
        for (url, index) in inputs {
            try Task.checkCancellation()
            let access = index != nil && url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { result.incomplete = true; continue }
            buckets[size, default: []].append((url, index))
        }
        for bucket in buckets.values where bucket.count > 1 {
            if !incoming.isEmpty && !bucket.contains(where: { $0.1 != nil }) { continue }
            var matches: [SHA256.Digest: [URL]] = [:]
            for (url, index) in bucket {
                try Task.checkCancellation()
                let access = index != nil && url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    var hash = SHA256()
                    while let data = try file.read(upToCount: 256 * 1024), !data.isEmpty {
                        try Task.checkCancellation()
                        hash.update(data: data)
                    }
                    let digest = hash.finalize()
                    if let index, matches[digest] != nil { result.duplicateIndices.insert(index) }
                    matches[digest, default: []].append(url)
                } catch is CancellationError { throw CancellationError() }
                catch { result.incomplete = true }
            }
            result.groups += matches.values.filter { $0.count > 1 }
        }
        result.groups.sort { $0[0].lastPathComponent < $1[0].lastPathComponent }
        return result
    }
}
