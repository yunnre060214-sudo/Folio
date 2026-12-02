import Foundation

struct ZIP {
    private struct Entry {
        let flags: Int
        let method: Int
        let checksum: UInt32
        let compressedSize: Int
        let size: Int
        let offset: Int
    }

    private let archive: Data
    private let entries: [String: Entry]
    private let directoryOffset: Int

    init(_ archive: Data) throws {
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
        guard count == archive.number(at: footer + 8, bytes: 2), count < 65_535,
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
            guard next <= start + size,
                  let name = String(data: archive[(cursor + 46)..<(cursor + 46 + nameLength)], encoding: .utf8),
                  entries[name] == nil else { throw ImportError.archive }
            entries[name] = Entry(flags: archive.number(at: cursor + 8, bytes: 2),
                                  method: archive.number(at: cursor + 10, bytes: 2),
                                  checksum: UInt32(archive.number(at: cursor + 16, bytes: 4)),
                                  compressedSize: archive.number(at: cursor + 20, bytes: 4),
                                  size: archive.number(at: cursor + 24, bytes: 4),
                                  offset: archive.number(at: cursor + 42, bytes: 4))
            cursor = next
        }
        self.archive = archive
        self.entries = entries
        self.directoryOffset = start
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    func data(_ name: String, limit: Int = 12 * 1_024 * 1_024) throws -> Data {
        guard let entry = entries[name], entry.offset + 30 <= directoryOffset,
              archive.number(at: entry.offset, bytes: 4) == 0x04034b50 else { throw ImportError.archive }
        guard entry.flags & 1 == 0 else { throw ImportError.protected }
        guard entry.size <= limit else { throw ImportError.tooLarge }
        let start = entry.offset + 30 + archive.number(at: entry.offset + 26, bytes: 2) +
            archive.number(at: entry.offset + 28, bytes: 2)
        let end = start + entry.compressedSize
        guard end <= directoryOffset else { throw ImportError.archive }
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
            throw ImportError.archive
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
