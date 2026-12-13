#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit

/// Deterministic data for the visual-review tests. These fixtures use the real model and
/// simulator-local storage. Neither the Figma exports nor fixture artwork ships in the IPA.
@MainActor enum FolioReviewFixtures {
    static let primaryBookID = "folio-review-seawind"
    static let mathBookID = "folio-review-math"
    static let noteID = UUID(uuidString: "00000000-0000-0000-0003-000000000003")!
    static let activeChapter = 11
    static let selectedQuote = "起风的时候，去渡口等我。"
    static let initialNote = "渡口已经拆了，信是谁寄来的？"
    static let fontAlias = "玄三粗体"

    static let shelfBoards: Set<String> = [
        "A1", "B1", "B2", "B3", "B4", "B5", "B6",
        "C1", "C2", "C3", "C4", "C5", "C6",
        "G5", "G6", "H1", "H3", "H4", "H5", "H6", "J1", "J2", "J4", "J5", "K1", "K5", "L2",
    ]

    static func openBookID(for board: String) -> String? {
        if shelfBoards.contains(board) { return nil }
        return ["I1", "I2", "I3", "I4", "I5", "M1"].contains(board) ? mathBookID : primaryBookID
    }

    static func make(in root: URL, board: String) throws -> Library {
        let files = FileManager.default
        let filesByBook = root.appendingPathComponent("Books", isDirectory: true)
        let covers = root.appendingPathComponent("Covers", isDirectory: true)
        try files.createDirectory(at: filesByBook, withIntermediateDirectories: true)
        try files.createDirectory(at: covers, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        let typography = ReadingSettings.factory
        try encoder.encode(typography).write(to: root.appendingPathComponent("reading.json"))
        var appearance = AppearanceSettings()
        if ["A6", "H6"].contains(board) { appearance.interface = .dark }
        try encoder.encode(appearance).write(to: root.appendingPathComponent("appearance.json"))
        var books = [Book]()

        if !["B6", "C1", "C2", "C3", "C5", "C6"].contains(board) {
            let seawind = seawindDocument(board: board)
            if ["E2", "E3"].contains(board) {
                let parsed = try TextImport.scanChapters(in: seawind.text)
                precondition(seawind.chapters.count == 32 && parsed.chapters.count == 34
                             && parsed.report.numberingCount == 1 && parsed.report.duplicateCount == 1
                             && parsed.report.warnings.count == 2,
                             "Rescan fixture did not produce 34 chapters and one gap plus one duplicate: \(parsed.report.warnings)")
            }
            let md = markdownDocument()
            let items: [(String, String, String, BookFormat, BookDocument, Double)] = [
                (primaryBookID, "海风来信", "沈岚", .txt, seawind, 0.42),
                ("folio-review-snow", "雪线以北", "周遥", .epub, brief("雪线以北", text: "橙色的帐篷落在浮雪上。"), 0.18),
                ("folio-review-moon", "月亮与钟楼", "林望", .epub, brief("月亮与钟楼", text: "夜幕渐渐沉了下去。"), 0),
                ("folio-review-plants", "草木小记", "叶秋", .epub, brief("草木小记", text: "花在薄薄的晨露里打开了。"), 1),
                (mathBookID, "数学札记", "陆衡", .md, md, openBookID(for: board) == mathBookID ? 0 : 0.63),
                ("folio-review-city", "飞鸟归城", "顾清", .epub, brief("飞鸟归城", text: "江面上映着回城的群鸟。"), 0),
            ]
            for (index, item) in items.enumerated() {
                let (id, title, author, format, doc, fraction) = item
                try doc.validate(in: doc.text as NSString)
                var book = Book(id: id, title: title, author: author, format: format,
                                length: doc.text.utf16.count,
                                position: Int(Double(max(0, doc.text.utf16.count - 1)) * fraction))
                book.opened = Date(timeIntervalSince1970: 1_780_000_000 - Double(index * 86_400))
                book.readerOpened = fraction > 0
                if fraction == 1 {
                    // Complete coverage, not just a cursor at the final character, signals 已读.
                    var full = ChapterReadCoverage()
                    full.insert(.init(start: 0, end: book.length))
                    book.chapterReadCoverage = full
                }
                var storedDocument = doc
                if index == 0 {
                    book.position = board == "I6" ? doc.chapters[activeChapter].start : doc.chapters[activeChapter].bodyStart
                    var coverage = ChapterReadCoverage()
                    coverage.insert(.init(start: 0, end: doc.chapters[activeChapter].start))
                    book.chapterReadCoverage = coverage
                    if ["C4", "D5", "F4", "F5", "F6", "J6", "K4", "K6", "L4", "M5"].contains(board) {
                        book.marks = marks(in: doc, board: board)
                    }
                    if board == "D3" { book.returnPosition = doc.chapters[activeChapter - 1].bodyStart }
                    if board == "J3" {
                        var local = typography
                        local.lineSpacing += 2
                        book.typography = local
                    }
                    if board == "J2" {
                        let original = try importSource(revised: false)
                        storedDocument = try BookLoader.prepare(original).item.document
                        book.sourceDigest = original.digest
                        book.length = storedDocument.text.utf16.count
                        let opening = storedDocument.chapters.first { $0.number == "第十二章" }
                        book.position = opening?.bodyStart ?? 0
                        book.marks = marks(in: storedDocument, board: "C4")
                        var oldCoverage = ChapterReadCoverage()
                        if let opening { oldCoverage.insert(.init(start: 0, end: opening.start)) }
                        book.chapterReadCoverage = oldCoverage
                        let folder = root.appendingPathComponent("Originals").appendingPathComponent(id)
                        try files.createDirectory(at: folder, withIntermediateDirectories: true)
                        try original.data.write(to: folder.appendingPathComponent(original.filename))
                    } else {
                        let original = try BookImportSource(filename: "海风来信.txt", data: Data(doc.text.utf8))
                        book.sourceDigest = original.digest
                        let folder = root.appendingPathComponent("Originals").appendingPathComponent(id)
                        try files.createDirectory(at: folder, withIntermediateDirectories: true)
                        try original.data.write(to: folder.appendingPathComponent(original.filename))
                    }
                }
                if id == mathBookID {
                    book.formattedReading = board != "I3"
                    if board == "I3" {
                        var plain = typography
                        plain.fontName = ReadingSettings.systemFontName
                        plain.size = 17
                        plain.indent = .none
                        plain.paragraphSpacing = 0
                        plain.lineSpacing = 8
                        plain.topPadding = 16
                        plain.compactBlankLines = false
                        book.typography = plain
                    }
                }
                try encoder.encode(storedDocument).write(to: filesByBook.appendingPathComponent(id + ".json"))
                if let cover = cover(index: index) {
                    try cover.write(to: covers.appendingPathComponent(id + ".jpg"))
                }
                books.append(book)
            }
        }
        try encoder.encode(books).write(to: root.appendingPathComponent("library.json"))
        let library = Library(root: root)
        if ["G4", "G5", "G6", "J5", "L2"].contains(board),
           let raw = ProcessInfo.processInfo.environment["FOLIO_QA_FACE"],
           raw.count < 4_096, let bytes = Data(base64Encoded: raw) {
            let font = root.appendingPathComponent("visual-check.ttf")
            try bytes.write(to: font)
            let face = try library.importFont(font)
            try library.setDisplayName(fontAlias, for: face)
        }
        return library
    }

    static func invalidFontFile() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("损坏的字体.ttf")
        try Data("not a font".utf8).write(to: url)
        return url
    }

    private static let story = """
    船离开码头的时候，天还没有亮。雾从两岸慢慢合拢，把沿江的灯火一盏盏收了进去。

    我在甲板上拆开那封信。信封上没有地址，只有一枚褪了色的邮票，和父亲惯常写在落款处的小字。

    「起风的时候，去渡口等我。」

    这句话我小时候听过许多次。那时家里住在江的另一边，放学以后，我常常抱着书包，坐在堤岸的石阶上等最后一班渡船。

    船工记得我。他总是远远地叫一声，把缆绳抛到岸上，等我跑近了才伸手接过书包。

    可那座渡口，十年前就已经拆了。今天早上，我却在信封里摸到一张船票。背面的日期，恰好是明天。
    """

    private static let chapterTitles = [
        "南岸的来信", "旧码头", "潮水将至", "夜航", "回声", "出发", "山色",
        "起航之前", "旧信封", "穿过群岛", "风向变了", "雾中的渡口",
        "海上来客", "临时停靠", "回程船票", "雨夜", "没有寄出的信",
        "落帆", "渡口旧事", "守望", "离岸", "云中灯火", "等待", "暮海",
        "折叠的纸页", "潮线", "星河", "最后的渡口", "陌生的船", "望岸", "终航", "天明",
    ]

    private static let numberWords = [
        "一", "二", "三", "四", "五", "六", "七", "八", "九", "十", "十一", "十二", "十三", "十四",
        "十五", "十六", "十七", "十八", "十九", "二十", "二十一", "二十二", "二十三", "二十四",
        "二十五", "二十六", "二十七", "二十八", "二十九", "三十", "三十一", "三十二",
    ]

    private enum ImportEdition: Equatable { case original, revised }

    private static func seawindDocument(board: String, edition: ImportEdition? = nil) -> BookDocument {
        let prose = "潮水涨上堤岸，纸上的字迹渐渐有了微光。我们穿过寂静的长街，把封好的信留在了门边。"
        let longParagraph = String(repeating: prose, count: 5) + "\n"
        let isRescan = ["E2", "E3"].contains(board)
        let recognizeDiagnostics = isRescan || edition != nil
        let recognizeVolumes = isRescan || edition == .revised
        let showSavedVolume = ["A4", "D1", "E1", "E5", "E6", "L3"].contains(board)
        var source = ""
        if edition != nil { source.reserveCapacity(1_800_000) }
        var offset = 0
        var chapters: [Chapter] = []
        for (index, title) in chapterTitles.enumerated() {
            let volume = showSavedVolume && index == 6
            let number = volume ? "第二卷" : "第" + numberWords[index] + "章"
            let storedTitle = volume ? "沿岸的灯火" : title
            // The 2.9 fixture's saved directory keeps chapter 7, but its updated source
            // heading is a bare title. Two explicit volumes and a duplicate chapter with
            // real prose yield a 32 -> 34 rescan and exactly two genuine diagnostics.
            let rawHeading = recognizeDiagnostics && index == 6 ? "山色小记，随笔。"
                : number + "  " + storedTitle
            let volumePrelude: String
            switch index {
            case 0 where recognizeVolumes: volumePrelude = "第一卷  来信\n\n晚灯初亮时，收信人回到了岸边。\n\n"
            case 8 where recognizeVolumes: volumePrelude = "第二卷  沿岸的灯火\n\n沿岸的小路通向雾中的旧码头。\n\n"
            default: volumePrelude = ""
            }
            let heading = volumePrelude + rawHeading + "\n\n"
            var body: String
            switch index {
            case 0:
                body = "那年夏天，江上的雾散得格外晚。码头的时钟停在了五点一刻。"
            case 1:
                body = "整条街一间间关上了门。只剩河对岸的窗口还亮着。"
            case 2:
                body = "那只船在同一片海上走了二十七年。"
            case 8:
                body = "整个港口只剩下钟表店还亮着灯。"
            case 11:
                body = story.replacingOccurrences(of: "\n\n", with: "\n") + "\n渡口在旧地图上仍很清楚。"
            case 18:
                body = "我们沿江走了很久，终于在旧渡口附近找到那块路牌。"
            case 27:
                body = "一只白鸟掠过渡口，在船尾留下一圈细小的涟漪。"
            default:
                body = "江风沿着堤岸吹来，远处的窗子已经亮了。"
            }
            let filler: Int
            if edition != nil {
                // 1.8 MB of real UTF-8 text. Keep even the merged sixth/seventh
                // chapter below the real scanner's continuation threshold.
                filler = [5, 6].contains(index) ? 44 : 94
            } else if board == "D4" {
                // The real 56.8% seek coordinate falls inside chapter 19 in this document.
                switch index {
                case ..<activeChapter: filler = 24
                case activeChapter: filler = 12
                case 12...17: filler = 13
                case 18: filler = 26
                default: filler = 19
                }
            } else {
                filler = index < activeChapter ? 24 : (index == activeChapter ? 60 : (index < 24 ? 15 : 14))
            }
            let paragraph = edition == nil ? prose + "\n" : longParagraph
            body += "\n\n" + String(repeating: paragraph, count: filler) + "\n"
            if recognizeDiagnostics && index == 18 {
                body += "第十九章  渡口旧事\n\n他把旧信和刚写完的便笺分别收进了木盒。两份笔记的日期不同，纸面都有干涸的水痕。\n\n"
            }
            chapters.append(Chapter(start: offset, bodyStart: offset + heading.utf16.count,
                                    number: number, title: storedTitle, opensPage: index != activeChapter || board == "I6"))
            let section = heading + body
            source += section
            offset += section.utf16.count
        }
        return BookDocument(text: source, chapters: chapters, markupSource: false)
    }

    private static func markdownDocument() -> BookDocument {
        let source = #"""
        # 等差数列求和

        > 先观察首尾两项的和。

        把前 **n 项** 正写、倒写，再将两行相加。每一列的和都相同。

        $$
        S_n = \frac{n(n+1)}{2}
        $$

        ## 前四项

        | 项数 | 1 | 2 | 3 | 4 |
        | ---- | - | - | - | - |
        | 和 | 1 | 3 | 6 | 10 |

        [更多例题](https://example.org)
        """#
        return BookDocument(text: source, chapters: [
            Chapter(start: 0, bodyStart: 0, number: "第四章", title: "等差数列", opensPage: false),
        ], markupSource: true)
    }

    private static func brief(_ title: String, text: String) -> BookDocument {
        BookDocument(text: String(repeating: text + "\n\n", count: 90),
                     chapters: [Chapter(start: 0, bodyStart: 0, number: "第一章", title: title, opensPage: true)])
    }

    private static func marks(in doc: BookDocument, board: String) -> [ReadingMark] {
        let source = doc.text as NSString
        func anchor(_ quote: String, kind: ReadingMark.Kind, id: UUID, note: String = "") -> ReadingMark? {
            let range = source.range(of: quote)
            guard range.location != NSNotFound else { return nil }
            return ReadingMark(id: id, kind: kind, offset: range.location,
                               length: kind == .bookmark ? 0 : range.length, quote: quote, note: note)
        }
        func id(_ index: Int) -> UUID {
            UUID(uuidString: String(format: "00000000-0000-0000-0003-%012d", index))!
        }
        let currentPage: [(String, ReadingMark.Kind, UUID, String)] = [
            ("船离开码头的时候，天还没有亮。", .bookmark, id(1), ""),
            // D5 needs two *different* real offsets on the opened page even on
            // the smallest iPhone. Both anchors live in the first short paragraph.
            (board == "D5" ? "雾从两岸慢慢合拢，把沿江的灯火一盏盏收了进去。"
                          : "我在甲板上拆开那封信。", .bookmark, id(2), ""),
        ]
        let records: [(String, ReadingMark.Kind, UUID, String)] = [
            (selectedQuote, .note, noteID, initialNote),
            ("雾从两岸慢慢合拢，把沿江的灯火一盏盏收了进去。", .highlight, id(4), ""),
            ("整个港口只剩下钟表店还亮着灯。", .bookmark, id(6), ""),
            ("那只船在同一片海上走了二十七年。", .note, id(5), "船名与开篇呼应。"),
        ]
        let entries = board == "D5" ? currentPage : board == "C4" ? records + currentPage : records
        return entries.compactMap { anchor($0.0, kind: $0.1, id: $0.2, note: $0.3) }
    }

    private static func importSource(revised: Bool) throws -> BookImportSource {
        let variant: ImportEdition = revised ? .revised : .original
        let source = seawindDocument(board: "", edition: variant)
        return try BookImportSource(filename: "海风来信.txt", data: Data(source.text.utf8))
    }

    private static func markdownImportSource() -> Data {
        let divisions = [
            ("等差数列的定义", "相邻两项的差称为公差。"),
            ("公差为零", "此时各项都与首项相同。"),
            ("末项与公差", "用已知的项数和末项逆推首项。"),
            ("奇数项和偶数项", "比较两组首尾的配对方式。"),
            ("图形解释", "把数列的各项画成等宽的柱形。"),
            ("练习", "选择一组整数，验证用同一公式求和。"),
        ]
        let extra = divisions.map { "## " + $0.0 + "\n\n" + $0.1 }.joined(separator: "\n\n")
        return Data((markdownDocument().text + "\n\n" + extra + "\n").utf8)
    }

    static func importSamples(for board: String) throws -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func save(_ name: String, _ bytes: Data) throws -> URL {
            let path = dir.appendingPathComponent(name)
            try bytes.write(to: path)
            return path
        }
        let broken = Data("damaged archive fixture".utf8)
        if board == "C6" { return try [save("旧码头.zip", broken)] }

        let input = try importSource(revised: ["C4", "C5"].contains(board))
        let sea = try save(input.filename, input.data)
        guard board == "C5" else { return [sea] }

        let math = try save("数学札记.md", markdownImportSource())
        let city = try save("飞鸟归城.epub", sampleEPUB())
        return try [sea, math, city, save("旧码头.zip", broken)]
    }

    /// A minimal, uncompressed ZIP/EPUB generated locally for input to the actual EPUB parser.
    private static func sampleEPUB() -> Data {
        let items = [
            ("mimetype", "application/epub+zip"),
            ("META-INF/container.xml", """
            <?xml version="1.0"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>
            <rootfile full-path="book.opf" media-type="application/oebps-package+xml"/>
            </rootfiles></container>
            """),
            ("book.opf", """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="identifier">
            <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="identifier">folio-review-city</dc:identifier>
            <dc:title>飞鸟归城</dc:title><dc:language>zh-CN</dc:language><dc:creator>顾清</dc:creator></metadata>
            <manifest><item id="page" href="chapter.xhtml" media-type="application/xhtml+xml"/></manifest>
            <spine><itemref idref="page"/></spine></package>
            """),
            ("chapter.xhtml", """
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title></head>
            <body><h1>第一章</h1><p>江面上映着回城的群鸟。</p></body></html>
            """),
        ]
        var archive = Data()
        var directory = Data()
        func u16(_ value: Int, to data: inout Data) {
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(truncatingIfNeeded: value >> 8))
        }
        func u32(_ value: UInt32, to data: inout Data) {
            u16(Int(value & 0xFFFF), to: &data)
            u16(Int(value >> 16), to: &data)
        }
        for (name, value) in items {
            let filename = Data(name.utf8)
            let bytes = Data(value.utf8)
            let size = UInt32(bytes.count)
            let offset = UInt32(archive.count)
            var crc: UInt32 = ~0
            for byte in bytes {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0xEDB88320 : 0) }
            }
            crc = ~crc
            u32(0x04034B50, to: &archive)
            [20, 0x0800, 0, 0, 0x21].forEach { u16($0, to: &archive) }
            [crc, size, size].forEach { u32($0, to: &archive) }
            u16(filename.count, to: &archive)
            u16(0, to: &archive)
            archive.append(filename)
            archive.append(bytes)
            u32(0x02014B50, to: &directory)
            [20, 20, 0x0800, 0, 0, 0x21].forEach { u16($0, to: &directory) }
            [crc, size, size].forEach { u32($0, to: &directory) }
            [filename.count, 0, 0, 0, 0].forEach { u16($0, to: &directory) }
            [0, offset].forEach { u32($0, to: &directory) }
            directory.append(filename)
        }
        let directoryOffset = UInt32(archive.count)
        archive.append(directory)
        u32(0x06054B50, to: &archive)
        [0, 0, items.count, items.count].forEach { u16($0, to: &archive) }
        [UInt32(directory.count), directoryOffset].forEach { u32($0, to: &archive) }
        u16(0, to: &archive)
        return archive
    }

    /// Procedural mock covers, deliberately not copied from the supplied Figma exports.
    private static func cover(index: Int) -> Data? {
        let palette: [(UInt32, UInt32, UInt32)] = [
            (0xEBC296, 0x517C78, 0x173D3E), (0xE1D9BB, 0x527A94, 0x182F52),
            (0x9B3A14, 0xE8AB3C, 0x67270E), (0x385448, 0xD9CCA0, 0x242F22),
            (0x203450, 0xD5B466, 0x132235), (0xDB9B7F, 0xAD5B41, 0x362A26),
        ]
        func color(_ n: UInt32) -> UIColor {
            UIColor(red: CGFloat((n >> 16) & 255) / 255, green: CGFloat((n >> 8) & 255) / 255,
                    blue: CGFloat(n & 255) / 255, alpha: 1)
        }
        let (sky, land, shore) = palette[index]
        let size = CGSize(width: 360, height: 520)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true; format.scale = 1
        let drawing = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let ctx = renderer.cgContext
            let frame = CGRect(origin: .zero, size: size)
            ctx.setFillColor(color(sky).cgColor)
            ctx.fill(frame)
            ctx.setFillColor(color(index == 4 ? land : 0xEFAD63).cgColor)
            ctx.fillEllipse(in: CGRect(x: index == 2 ? 65 : 238, y: 60, width: index == 2 ? 216 : 76,
                                       height: index == 2 ? 216 : 76))
            for strip in 0..<16 {
                let y = 199 + 19 * CGFloat(strip)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: 0, y: y))
                for x in stride(from: 9, through: 360, by: 9) {
                    let phase = Double(x) / 32 + Double(strip) * 1.15
                    ctx.addLine(to: CGPoint(x: CGFloat(x), y: y + CGFloat(sin(phase) * 25 + cos(phase * 2.2) * 9)))
                }
                ctx.addLine(to: CGPoint(x: size.width, y: size.height))
                ctx.addLine(to: CGPoint(x: 0, y: size.height))
                ctx.closePath()
                ctx.setFillColor(color(strip.isMultiple(of: 3) ? shore : land).withAlphaComponent(0.63).cgColor)
                ctx.fillPath()
            }
            for k in 0..<340 {
                let x = CGFloat((k * 251 + index * 73) % 360)
                let y = CGFloat((k * k * 43 + index * 41) % 520)
                ctx.setFillColor(UIColor.white.withAlphaComponent(k.isMultiple(of: 13) ? 0.3 : 0.1).cgColor)
                ctx.fill(CGRect(x: x, y: y, width: CGFloat(k % 13 + 1), height: 1))
            }
        }
        return drawing.jpegData(compressionQuality: 0.82)
    }
}
#endif
