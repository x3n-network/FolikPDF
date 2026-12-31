import Foundation
import zlib

// Store already-compressed PDFs without rewriting them or buffering a whole batch.
nonisolated enum SelectionArchive {
    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    static func stage(_ urls: [URL]) throws -> URL {
        guard !urls.isEmpty, urls.count < Int(UInt16.max) else { throw CocoaError(.fileWriteInvalidFileName) }
        let folder = try DocumentExporter.makeExportDirectory(in: DocumentExporter.exportRoot)
        let output = folder.appendingPathComponent("Folik PDFs.zip")
        do {
            try Data().write(to: output, options: [.withoutOverwriting, .completeFileProtection])
            let file = try FileHandle(forWritingTo: output)
            do {
                try write(urls, to: file)
                try file.close()
                return output
            } catch { try? file.close(); throw error }
        } catch {
            DocumentExporter.removeExport(at: output)
            throw error
        }
    }

    private static func write(_ urls: [URL], to file: FileHandle) throws {
        var directory = Data()
        var seen = Set<String>()
        let limit = UInt64(UInt32.max)
        for url in urls {
            try Task.checkCancellation()
            let name = url.lastPathComponent
            let path = Data(name.utf8)
            guard url.pathExtension.lowercased() == "pdf", !name.contains("\\"), !name.contains(":"),
                  path.count < Int(UInt16.max), seen.insert(name.lowercased()).inserted,
                  try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]).isRegularFile == true,
                  try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            let offset = try file.offset()
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            let size = try input.seekToEnd()
            guard size < limit, offset + size + UInt64(path.count + 30) < limit else { throw CocoaError(.fileReadTooLarge) }
            try input.seek(toOffset: 0)
            var header = Data()
            for value in [UInt16(20), 0x0800, 0, 0, 0x0021] { append(value, to: &header) }
            append(UInt32(0), to: &header)
            append(UInt32(size), to: &header)
            append(UInt32(size), to: &header)
            append(UInt16(path.count), to: &header)
            append(UInt16(0), to: &header)
            var local = Data()
            append(UInt32(0x04034b50), to: &local)
            try file.write(contentsOf: local + header + path)
            var checksum: uLong = 0
            var total: UInt64 = 0
            while let chunk = try input.read(upToCount: 262144), !chunk.isEmpty {
                try Task.checkCancellation()
                total += UInt64(chunk.count)
                guard total <= size else { throw CocoaError(.fileReadCorruptFile) }
                checksum = chunk.withUnsafeBytes { crc32(checksum, $0.bindMemory(to: Bytef.self).baseAddress, uInt(chunk.count)) }
                try file.write(contentsOf: chunk)
            }
            guard total == size else { throw CocoaError(.fileReadCorruptFile) }
            let end = try file.offset()
            var crc = Data()
            append(UInt32(checksum), to: &crc)
            header.replaceSubrange(10..<14, with: crc)
            try file.seek(toOffset: offset + 14)
            try file.write(contentsOf: crc)
            try file.seek(toOffset: end)
            append(UInt32(0x02014b50), to: &directory)
            append(UInt16(20), to: &directory)
            directory.append(header)
            directory.append(Data(count: 10))
            append(UInt32(offset), to: &directory)
            directory.append(path)
        }
        let offset = try file.offset()
        guard offset + UInt64(directory.count) + 22 < limit else { throw CocoaError(.fileReadTooLarge) }
        var footer = Data()
        append(UInt32(0x06054b50), to: &footer)
        append(UInt32(0), to: &footer)
        append(UInt16(urls.count), to: &footer)
        append(UInt16(urls.count), to: &footer)
        append(UInt32(directory.count), to: &footer)
        append(UInt32(offset), to: &footer)
        append(UInt16(0), to: &footer)
        try file.write(contentsOf: directory)
        try file.write(contentsOf: footer)
    }
}
