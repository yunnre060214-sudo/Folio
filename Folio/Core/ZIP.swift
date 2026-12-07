import Foundation

struct ZIP {
    private struct Entry {
        let flags: Int
        let method: Int
        let checksum: UInt32
        let compressedSize: Int
        let size: Int
        let offset: Int
        let directoryName: Range<Int>
        let isRegularFile: Bool
    }

    private let archive: Data
    private let entries: [String: Entry]
    private let directoryOffset: Int

    init(_ bytes: Data) throws {
        let archive = bytes.startIndex == 0 ? bytes : Data(bytes)
        guard archive.count >= 22 else { throw ImportError.archive }
        var footer: Int?
        for offset in stride(from: archive.count - 22, through: max(0, archive.count - 65_557), by: -1) {
            if archive.number(at: offset, bytes: 4) == 0x06054b50,
               offset + 22 + archive.number(at: offset + 20, bytes: 2) == archive.count {
                footer = offset
                break
            }
        }
        guard let footer, archive.number(at: footer + 4, bytes: 4) == 0 else { throw ImportError.archive }
        let count = archive.number(at: footer + 10, bytes: 2)
        let size = archive.number(at: footer + 12, bytes: 4)
        let start = archive.number(at: footer + 16, bytes: 4)
        guard count == archive.number(at: footer + 8, bytes: 2), count <= 10_000,
              start + size <= footer else { throw ImportError.archive }
        var entries: [String: Entry] = [:]
        var cursor = start
        for _ in 0..<count {
            guard cursor + 46 <= start + size, archive.number(at: cursor, bytes: 4) == 0x02014b50 else {
                throw ImportError.archive
            }
            let nameLength = archive.number(at: cursor + 28, bytes: 2)
            let extras = archive.number(at: cursor + 30, bytes: 2)
            let comment = archive.number(at: cursor + 32, bytes: 2)
            let next = cursor + 46 + nameLength + extras + comment
            let flags = archive.number(at: cursor + 8, bytes: 2)
            guard nameLength > 0, nameLength <= 4_096, next <= start + size else { throw ImportError.archive }
            let nameRange = (cursor + 46)..<(cursor + 46 + nameLength)
            let nameBytes = archive[nameRange]
            let legacy = flags & 0x800 == 0 ? TextEncoding.gb18030.foundation : nil
            let name = String(data: nameBytes, encoding: .utf8) ??
                legacy.flatMap { String(data: nameBytes, encoding: $0) }
            guard let name, !name.contains("\0"), entries[name] == nil else { throw ImportError.archive }
            let mode = archive.number(at: cursor + 38, bytes: 4) >> 16 & 0xF000
            entries[name] = Entry(flags: flags,
                                  method: archive.number(at: cursor + 10, bytes: 2),
                                  checksum: UInt32(archive.number(at: cursor + 16, bytes: 4)),
                                  compressedSize: archive.number(at: cursor + 20, bytes: 4),
                                  size: archive.number(at: cursor + 24, bytes: 4),
                                  offset: archive.number(at: cursor + 42, bytes: 4),
                                  directoryName: nameRange,
                                  isRegularFile: !name.hasSuffix("/") && (mode == 0 || mode == 0x8000))
            cursor = next
        }
        self.archive = archive
        self.entries = entries
        self.directoryOffset = start
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    var regularFileNames: [String] {
        entries.compactMap { name, entry in
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            let safe = !name.contains("\\") && !name.contains(":") &&
                parts.allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") && $0 != "__MACOSX" }
            return entry.isRegularFile && safe ? name : nil
        }.sorted()
    }

    func size(of name: String) throws -> Int {
        guard let entry = entries[name], entry.isRegularFile else { throw ImportError.archive }
        return entry.size
    }

    func data(_ name: String, limit: Int = 12 * 1_024 * 1_024) throws -> Data {
        guard let entry = entries[name], entry.isRegularFile, entry.offset + 30 <= directoryOffset,
              archive.number(at: entry.offset, bytes: 4) == 0x04034b50 else { throw ImportError.archive }
        guard entry.flags & 1 == 0 else { throw ImportError.protected }
        guard entry.size <= limit else { throw ImportError.tooLarge }
        let localFlags = archive.number(at: entry.offset + 6, bytes: 2)
        let localMethod = archive.number(at: entry.offset + 8, bytes: 2)
        let localNameLength = archive.number(at: entry.offset + 26, bytes: 2)
        let localName = (entry.offset + 30)..<(entry.offset + 30 + localNameLength)
        let start = localName.upperBound + archive.number(at: entry.offset + 28, bytes: 2)
        let end = start + entry.compressedSize
        guard localFlags == entry.flags, localMethod == entry.method, end <= directoryOffset,
              archive[localName].elementsEqual(archive[entry.directoryName]) else {
            throw ImportError.archive
        }
        let input = archive.subdata(in: start..<end)
        let output: Data
        switch entry.method {
        case 0:
            guard entry.size == entry.compressedSize else { throw ImportError.archive }
            output = input
        case 8:
            var decoded = Data(count: entry.size)
            let success = input.withUnsafeBytes { source in
                decoded.withUnsafeMutableBytes { destination in
                    folio_inflate(source.bindMemory(to: UInt8.self).baseAddress, entry.compressedSize,
                                  destination.bindMemory(to: UInt8.self).baseAddress, entry.size)
                }
            }
            guard success == 1 else { throw ImportError.archive }
            output = decoded
        default:
            throw ImportError.unsupportedCompression
        }
        guard output.withUnsafeBytes({ folio_crc32($0.bindMemory(to: UInt8.self).baseAddress, entry.size) }) == entry.checksum
        else { throw ImportError.archive }
        return output
    }
}

private extension Data {
    func number(at index: Int, bytes: Int) -> Int {
        var value = 0
        for byte in 0..<bytes { value |= Int(self[index + byte]) << (8 * byte) }
        return value
    }
}
