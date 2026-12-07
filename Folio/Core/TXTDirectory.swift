import Foundation

/// A two-pass recognizer for automatic TXT only. Comparison strings never replace
/// the saved text. Offsets below always belong to the original NSString.
enum TXTDirectory {
    struct Hit {
        var chapter: Chapter
        let row: Int                // non-blank row, including every body line
        var needsSeries = false
        var weak: Int?              // generic list-like numerals need neighbours
        var signature: String {
            (chapter.number + " " + chapter.title).folding(options: [.widthInsensitive, .caseInsensitive],
                                                          locale: Locale(identifier: "en_US_POSIX"))
                .filter { !$0.isWhitespace }
        }
    }

    private static let numerals = "0-9０-９〇零一二两兩三四五六七八九十百千萬万壹贰貳叁參肆伍陆陸柒捌玖拾佰仟"
    private static let weak = rx("^([\(numerals)]{1,7})[.．、][ \\t　]*(.+)$")
    private static let punctuated = rx("^(第[ \\t　]*[\(numerals)]+[ \\t　]*[章节節回话話])[ \\t　：:]+(.+)$")
    private static let latin = rx(#"^(chapter|volume|part|book)\s+([0-9０-９]{1,6}|[ivxlcdm]{1,12})(?=$|[\s:：.．—–-])(.*)$"#)
    private static let split = rx("[\\s|｜:：—]+(?=第[\\s\(numerals)]+[章节節回话話])")
    private static let pageLeader = rx(#"(?:[.．·]{3,}|…{2,}|[─━]{3,})\s*[0-9０-９]{1,6}\s*$"#)
    private static let section = rx(#"^(序|序言|序言一|跋|外传|外傳|後序|后序|序曲|尾章|正文完|附篇)(?:$|[ \t　：:]+(.+)$)"#)
    private static let edges = CharacterSet(charactersIn: "=＝*＊━─═◆◇■□★☆✦✧◎●○※_＿-－—─~～#＃")
    private static let wrappers: [(Character, Character)] = [("【","】"),("[","]"),("［","］"),("〔","〕"),("〖","〗"),("《","》")]
    private static let suffixEdges = TextImport.trim.union(CharacterSet(charactersIn: "：:.．—–-"))
    private static let sentence = CharacterSet(charactersIn: "。；;“”「」")
    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static func match(_ r: NSRegularExpression, _ s: String) -> NSTextCheckingResult? {
        r.firstMatch(in: s, range: NSRange(location: 0, length: s.utf16.count))
    }

    private static func clean(_ input: String) -> String {
        var s = input.trimmingCharacters(in: TextImport.trim)
        // Strip balanced framing only: punctuation inside the actual title stays.
        for _ in 0..<3 {
            if let first = s.first, let last = s.last, s.count >= 2,
               wrappers.contains(where: { $0.0 == first && $0.1 == last }) {
                s = String(s.dropFirst().dropLast()).trimmingCharacters(in: TextImport.trim)
            } else if let a = s.unicodeScalars.first, let b = s.unicodeScalars.last,
                      edges.contains(a), edges.contains(b) {
                let cut = s.trimmingCharacters(in: edges).trimmingCharacters(in: TextImport.trim)
                guard cut != s else { break }; s = cut
            } else { break }
        }
        return s
    }

    private static func plausible(_ s: String) -> Bool {
        s.count <= 50 && s.rangeOfCharacter(from: sentence) == nil && !s.contains("\t")
    }

    static func roman(_ s: String) -> Int? {
        let table: [(Int,String)] = [(1000,"m"),(900,"cm"),(500,"d"),(400,"cd"),(100,"c"),(90,"xc"),
                                    (50,"l"),(40,"xl"),(10,"x"),(9,"ix"),(5,"v"),(4,"iv"),(1,"i")]
        let input = s.lowercased()
        guard !input.isEmpty, input.count <= 12 else { return nil }
        var rest = input[...], total = 0
        for (n, token) in table {
            while rest.hasPrefix(token) { total += n; rest = rest.dropFirst(token.count) }
        }
        guard rest.isEmpty, (1...3999).contains(total) else { return nil }
        var left = total, canonical = ""
        for (n,t) in table { while left >= n { canonical += t; left -= n } }
        return canonical == input ? total : nil
    }

    private static let initials = CharacterSet(charactersIn: "第卷部篇上中下终終楔序引前尾后後结結附番跋外正" + numerals + "0123456789０１２３４５６７８９cCvVpPbB【[［〔〖《").union(edges)
    static func mayStart(_ line: String) -> Bool {
        line.trimmingCharacters(in: TextImport.trim).unicodeScalars.first.map(initials.contains) ?? false
    }

    static func isContentsLabel(_ line: String) -> Bool {
        ["目录", "目錄", "contents", "tableofcontents"].contains(clean(line)
            .trimmingCharacters(in: CharacterSet(charactersIn: "：:")).filter { !$0.isWhitespace }.lowercased())
    }

    static func isPageLine(_ line: String) -> Bool { match(pageLeader, clean(line)) != nil }

    static func hits(_ raw: String, start: Int, end: Int, row: Int) -> [Hit] {
        let s = clean(raw)
        guard !s.isEmpty else { return [] }
        func hit(_ pair: (String,String), at start: Int, body: Int, weak: Int? = nil) -> Hit {
            Hit(chapter: Chapter(start: start, bodyStart: body, number: pair.0, title: pair.1, opensPage: true),
                row: row, weak: weak)
        }
        // Both labels are explicit and both anchor to real, different source positions.
        if let boundary = match(split, raw) {
            let pos = NSMaxRange(boundary.range), ns = raw as NSString
            let left = clean(ns.substring(to: boundary.range.location)), right = clean(ns.substring(from: pos))
            if let v = TextImport.heading(left), TextImport.isVolume(v.0),
               let c = TextImport.heading(right, numberedOnly: true), !TextImport.isVolume(c.0) {
                return [hit(v, at: start, body: start + pos), hit(c, at: start + pos, body: end)]
            }
        }
        if let m = match(weak, s) {
            let ns = s as NSString, label = ns.substring(with: m.range(at: 1))
            let title = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: TextImport.trim)
            guard plausible(title), title.rangeOfCharacter(from: CharacterSet(charactersIn: "：:＝=×→")) == nil, title.first?.isNumber != true, let value = ChapterReport.ordinal(label),
                  value > 0, value < 100_000 else { return [] }
            return [hit((label,title), at: start, body: end, weak: value)]
        }
        if let m = match(latin, s) {
            let ns = s as NSString, digits = ns.substring(with: m.range(at: 2))
            let title = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: suffixEdges)
            guard digits.allSatisfy(\.isNumber) || roman(digits) != nil, plausible(title) else { return [] }
            return [hit((ns.substring(to: NSMaxRange(m.range(at: 2))), title), at: start, body: end)]
        }
        if let p = TextImport.heading(s) {
            // A reference or sentence after a separator is still body, regardless of numbering.
            let bad = ["所述","所说","所說","所示","提到的","中提到","中写道","中寫道","中介绍","中介紹","里的","裡的","讲的是","講的是",
                       "中规定","中規定","，",",","。"]
            if bad.contains(where: { p.1.hasPrefix($0) }) { return [] }
            return [hit(p, at: start, body: end)]
        }
        if let m = match(punctuated, s) {
            let ns = s as NSString, label = ns.substring(with: m.range(at: 1)), title = ns.substring(with: m.range(at: 2))
            if title.count <= 64, !title.contains("。"), !title.contains("\t"),
               !["的", "中提到", "中写道", "中规定", "所述", "说的是"].contains(where: { title.hasPrefix($0) }) {
                var candidate = hit((label,title), at: start, body: end)
                candidate.needsSeries = true
                return [candidate]
            }
        }
        if let m = match(section, s) {
            let ns = s as NSString, title = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
            if plausible(title) { return [hit((ns.substring(with: m.range(at: 1)),title), at: start, body: end)] }
        }
        return []
    }

    static func resolve(_ hits: [Hit], contentsRow: Int?, lastRow: Int, report: inout ChapterReport) throws -> [Chapter] {
        var omitted = Set<Int>()
        // A dense opening catalogue may run directly into the first real title.
        // Suppress a prefix only if its keys recur later in order. Keep the
        // repeated second occurrence (the first real chapter) even if adjacent.
        if !hits.isEmpty {
            let keys = hits.map(\.signature)
            var later: [String:Int] = [:]
            for i in keys.indices.reversed() { if later[keys[i]] == nil { later[keys[i]] = i } }
            var cursor = 0
            if let contentsRow {
                while cursor < hits.count && hits[cursor].row <= contentsRow { cursor += 1 }
            }
            let first = cursor
            var previousMatch = -1
            while cursor < hits.count, (cursor == first || hits[cursor].row <= hits[cursor - 1].row + 1),
                  let other = later[keys[cursor]], other > cursor, other > previousMatch {
                if cursor == first {
                    let nearStart = hits[cursor].row <= 16
                    let nearMarker = contentsRow.map { hits[cursor].row <= $0 + 2 } ?? false
                    if !nearStart && !nearMarker { break }
                }
                previousMatch = other
                cursor += 1
            }
            if cursor - first >= (contentsRow == nil ? 3 : 2) {
                for i in first..<cursor { omitted.insert(i) }
                report.contentsEntries += cursor - first
            }
        }
        // Bare numeric lists are intentionally conservative: two consecutive
        // headings of the same family, each followed by actual body, not list items.
        let live = hits.indices.filter { !omitted.contains($0) }
        func hasBody(_ slot: Int) -> Bool {
            let row = hits[live[slot]].row
            return slot + 1 < live.count ? hits[live[slot + 1]].row > row + 1 : lastRow > row
        }
        func pair(_ a: Int, _ b: Int) -> Bool {
            guard live.indices.contains(a), live.indices.contains(b), hasBody(a), hasBody(b),
                  let x = hits[live[a]].weak, let y = hits[live[b]].weak, y == x + 1 else { return false }
            return true
        }
        let explicit = live.filter { hits[$0].weak == nil && ChapterReport.ordinal(hits[$0].chapter.number) != nil }
        var orderedEvidence = Set<Int>()
        for (a,b) in zip(explicit, explicit.dropFirst()) {
            let x = hits[a].chapter.number, y = hits[b].chapter.number
            if x.last == y.last, let first = ChapterReport.ordinal(x), let second = ChapterReport.ordinal(y),
               second == first + 1 { orderedEvidence.insert(a); orderedEvidence.insert(b) }
        }
        var chapters: [Chapter] = []
        for i in live.indices {
            try Task.checkCancellation()
            let item = hits[live[i]]
            if item.needsSeries && !orderedEvidence.contains(live[i]) { report.weakEntries += 1; continue }
            if item.weak != nil && (!explicit.isEmpty || (!pair(i-1,i) && !pair(i,i+1))) { report.weakEntries += 1; continue }
            chapters.append(item.chapter)
        }
        return chapters
    }
}
