import Foundation
import CoreFoundation

enum TextEncoding: String, CaseIterable, Identifiable, Sendable {
    case automatic = "自动检测"
    case utf8 = "UTF-8"
    case utf16LE = "UTF-16 LE"
    case utf16BE = "UTF-16 BE"
    case gb18030 = "GB18030 / GBK"
    case big5 = "Big5"

    var id: Self { self }

    var foundation: String.Encoding? {
        switch self {
        case .automatic: return nil
        case .utf8: return .utf8
        case .utf16LE: return .utf16LittleEndian
        case .utf16BE: return .utf16BigEndian
        case .gb18030: return Self.foundation(.GB_18030_2000)
        case .big5: return Self.foundation(.big5)
        }
    }

    private static func foundation(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }

    private var byteOrderMark: [UInt8] {
        switch self {
        case .utf8: return [0xEF, 0xBB, 0xBF]
        case .utf16LE: return [0xFF, 0xFE]
        case .utf16BE: return [0xFE, 0xFF]
        default: return []
        }
    }

    static func decode(_ data: Data, using choice: Self) throws -> (text: String, encoding: Self, warning: String?) {
        if data.isEmpty { throw ImportError.empty }
        if choice != .automatic {
            guard let text = choice.decoded(data) else { throw ImportError.encoding }
            return (text, choice, qualityWarning(text))
        }
        for encoding in [Self.utf8, .utf16LE, .utf16BE] where data.starts(with: encoding.byteOrderMark) {
            guard let text = encoding.decoded(data) else { throw ImportError.encoding }
            return (text, encoding, qualityWarning(text))
        }

        let sample = Array(data.prefix(1_024))
        let oddZeroes = sample.enumerated().count { $0.offset % 2 == 1 && $0.element == 0 }
        let evenZeroes = sample.enumerated().count { $0.offset % 2 == 0 && $0.element == 0 }
        if max(oddZeroes, evenZeroes) > sample.count / 10, min(oddZeroes, evenZeroes) * 3 < max(oddZeroes, evenZeroes) {
            let encoding: Self = oddZeroes > evenZeroes ? .utf16LE : .utf16BE
            if let text = encoding.decoded(data) { return (text, encoding, qualityWarning(text)) }
        }
        if let text = Self.utf8.decoded(data) { return (text, .utf8, qualityWarning(text)) }

        // Single-byte punctuation, ASCII newlines, and Chinese chapter vocabulary help distinguish legacy encodings.
        var best: (text: String, encoding: Self, score: Int)?
        var runnerUp: Int?
        for encoding in [Self.gb18030, .big5, .utf16LE, .utf16BE] {
            try Task.checkCancellation()
            let isUTF16 = encoding == .utf16LE || encoding == .utf16BE
            if isUTF16 {
                let asciiMarkers = stride(from: 0, to: max(0, sample.count - 1), by: 2).count { index in
                    encoding == .utf16LE ? (sample[index] == 10 && sample[index + 1] == 0) :
                        (sample[index] == 0 && sample[index + 1] == 10)
                }
                if asciiMarkers == 0 { continue }
            }
            guard let text = encoding.decoded(data) else { continue }
            let score = languageScore(text)
            if score > (best?.score ?? Int.min) {
                runnerUp = best?.score
                best = (text, encoding, score)
            } else if score > (runnerUp ?? Int.min) { runnerUp = score }
        }
        if let best {
            let uncertain = runnerUp.map { best.score - $0 <= max(8, abs(best.score) / 14) } ?? false
            return (best.text, best.encoding, qualityWarning(best.text) ?? (uncertain ?
                    "多种编码都可解读这份文本。请核对正文预览，必要时手动切换编码。" : nil))
        }
        throw ImportError.encoding
    }

    private static func qualityWarning(_ text: String) -> String? {
        // Flag recurring mojibake signatures, never transcode or repair the original.
        let prefix = String(text.prefix(3_000))
        let patterns = ["锟斤拷", "ï¿½", "â€™", "â€œ", "â€", "Ã©", "Ã¨", "ã€", "銆傘"]
        let count = patterns.reduce(0) { $0 + prefix.components(separatedBy: $1).count - 1 }
        return count >= 2 ? "样本文字含多处常见乱码痕迹。请核对预览；若源文件已乱码，切换编码可能无效。" : nil
    }

    private func decoded(_ data: Data) -> String? {
        guard let foundation else { return nil }
        let bom = byteOrderMark
        let bytes = !bom.isEmpty && data.starts(with: bom) ? data.dropFirst(bom.count) : data
        if (self == .utf16LE || self == .utf16BE) && bytes.count % 2 != 0 { return nil }
        guard let text = String(data: bytes, encoding: foundation), !text.contains("\0") else { return nil }
        let unusual = text.unicodeScalars.prefix(8_192).count {
            let value = $0.value
            return (value < 32 && ![9, 10, 12, 13].contains(value)) ||
                (0x7F...0x9F).contains(value) || value == 0xFFFD || value == 0xFFFE
        }
        guard unusual == 0 else { return nil }
        return text
    }

    private static let common = Set("的一是了我不在人有他这這中大来來上个個到说說着著也为為就和你们們得她下之而天什对對还還以里裡地从從第章節节进進开開书書時國读讀東見过過后後會会聽听聲声雨門门風风。！？：，、\n".unicodeScalars)

    private static func languageScore(_ text: String) -> Int {
        text.unicodeScalars.prefix(5_000).reduce(into: 0) { score, scalar in
            if common.contains(scalar) { score += 8 }
            else if (0x3400...0x9FFF).contains(scalar.value) { score += 1 }
            else if (0xE000...0xF8FF).contains(scalar.value) { score -= 5 }
        }
    }
}

extension TextImport {
    static func decode(_ data: Data) throws -> String {
        try TextEncoding.decode(data, using: .automatic).text
    }
}
