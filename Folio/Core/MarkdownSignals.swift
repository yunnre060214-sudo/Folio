import Foundation

/// A gate, not a Markdown parser. Parsing is performed by the bundled, source-positioned engine.
/// Plain novel prose stays on the native reader; only unambiguous markup enables the second layout.
enum MarkdownSignals {
    struct BlockState: Equatable {
        var marker: UInt16 = 0
        var width = 0

        mutating func consume(_ line: NSString) -> Bool {
            var i = 0
            while i < min(4, line.length), line.character(at: i) == 32 { i += 1 }
            guard i < 4, i < line.length else { return marker != 0 }
            let ch = line.character(at: i)
            guard ch == 96 || ch == 126 || ch == 36 || ch == 92 else { return marker != 0 }
            if ch == 92 {
                guard i + 1 < line.length else { return marker != 0 }
                let next = line.character(at: i + 1)
                if marker == 92, next == 93 { marker = 0; width = 0; return true }
                if marker == 0, next == 91, line.substring(from: i + 2).trimmingCharacters(in: .whitespaces).isEmpty {
                    marker = 92; width = 2; return true
                }
                return marker != 0
            }
            var j = i
            while j < line.length, line.character(at: j) == ch { j += 1 }
            let count = j-i
            guard count >= (ch == 36 ? 2 : 3) else { return marker != 0 }
            if marker == 0 || marker == ch && count >= width {
                let tail = line.substring(from: j)
                let empty = tail.trimmingCharacters(in: .whitespaces).isEmpty
                if marker != 0, empty { marker = 0; width = 0; return true }
                if marker == 0, (ch == 36 ? empty : (ch != 96 || !tail.contains("\u{60}"))) {
                    marker = ch; width = count; return true
                }
            }
            return marker != 0
        }
        var prefix: String {
            switch marker {
            case 92: return "\\[\n"
            case 36,96,126: return String(repeating: String(UnicodeScalar(marker)!), count: min(width, 512)) + "\n"
            default: return ""
            }
        }
    }

    /// TXT prose can contain a lone separator resembling a fence. Do not hide subsequent
    /// chapter headings unless that block has a real closing delimiter.
    static func closedBlocks(_ source: NSString) -> [NSRange] {
        guard source.rangeOfCharacter(from: CharacterSet(charactersIn:"\u{60}~$\\")).location != NSNotFound else { return [] }
        var result:[NSRange]=[], state=BlockState(), i=0, start=0
        while i<source.length {
            if Task.isCancelled { return [] }
            var end=0,contents=0
            source.getLineStart(nil,end:&end,contentsEnd:&contents,for:NSRange(location:i,length:0))
            let was=state.marker, line=source.substring(with:NSRange(location:i,length:min(contents-i,1024))) as NSString
            _=state.consume(line)
            if was==0, state.marker != 0 { start=i }
            if was != 0, state.marker==0 {
                guard result.count < 262_144 else { break } // Cap structural metadata on adversarially repetitive inputs.
                result.append(NSRange(location:start,length:end-start))
            }
            i=end
        }
        return result
    }
    private static let pattern = try! NSRegularExpression(pattern:
        #"(?m)^(?: {0,3}(?:#{1,6}[ \t]+\S|>[ \t]+\S|[-*+] \[[ xX]\] |[-+*][ \t]+\S)|[ \t]*\|?[ \t]*:?-{3,}:?[ \t]*\|[ \t]*:?-{3,}:?)|(?<!\\)(?:\x60+[^\x60\n]+\x60+|\*\*[^\s*\n][^*\n]{0,512}\*\*|(?<![\p{L}\p{N}_])__(?=\S)[^_\n]{1,512}__|(?<![\p{L}\p{N}*])\*(?=\S)[^*\n]{1,512}(?<!\s)\*(?![\p{L}\p{N}])|~~\S[^~\n]{0,512}~~|!?\[[^\]\n]{1,512}\]\([^)\n]{1,1024}\)|\$(?![\s$0-9])[^$\n]{1,1024}(?<!\s)\$|\$[0-9]+[+=*/^_{}\\-][^$\n]{1,1024}\$|\$\$[^$\n]{1,1024}\$\$|\\\([^\n]{1,1024}\\\)|\\\[[^\n]{1,1024}\\\])"#)
    static func detect(_ source: NSString) -> Bool {
        let probes = CharacterSet(charactersIn: "#>\u{60}~*[$\\|-")
        let value = source as String
        var i = 0
        // Bound each regex invocation, but don't ignore notation near the end of a long novel.
        while i < source.length {
            if Task.isCancelled { return false }
            let len = min(16_384, source.length - i), span = NSRange(location: i, length: len)
            if source.rangeOfCharacter(from: probes, range: span).location != NSNotFound,
               pattern.firstMatch(in: value, options: [.withTransparentBounds, .withoutAnchoringBounds], range: span) != nil { return true }
            if i+len == source.length { break }
            i += len-1024
        }
        return !closedBlocks(source).isEmpty
    }

    /// Determine open code/math fences at synthetic continuation starts. Each document is scanned at most
    /// once per open, on the background decode path, never once per swipe. No per-character map is retained.
    static func carry(for doc: BookDocument, source: NSString) -> [Int:String] {
        let starts = Set(doc.chapters.dropFirst().filter { !$0.opensPage }.map(\.start))
        guard !starts.isEmpty else { return [:] }
        var result: [Int:String] = [:], state = BlockState(), i = 0
        var prior = "", tablePrefix: String?
        let delimiter = try! NSRegularExpression(pattern: #"^ *\|? *:?-{3,}:? *(?:\| *:?-{3,}:? *)+\|? *$"#)
        while i < source.length {
            if Task.isCancelled { break }
            var end=0, contents=0
            source.getLineStart(nil,end:&end,contentsEnd:&contents,for:NSRange(location:i,length:0))
            let sample = source.substring(with:NSRange(location:i,length:min(contents-i,1024))) as NSString
            let line = sample as String
            if starts.contains(i) {
                if state.marker != 0 { result[i] = state.prefix }
                else if let tablePrefix, line.contains("|") { result[i] = tablePrefix }
            }
            if state.consume(sample) { tablePrefix=nil; prior="" }
            else {
                if tablePrefix == nil, prior.contains("|"), line.contains("-"),
                   delimiter.firstMatch(in:line,range:NSRange(location:0,length:sample.length)) != nil {
                    tablePrefix = prior + "\n" + line + "\n"
                } else if !line.contains("|") { tablePrefix=nil }
                prior=line
            }
            i=end
        }
        return result
    }
}
