#if DEBUG && targetEnvironment(simulator)
import Foundation

/// A UI-test launch uses its own temporary shelf, never the application's stored books.
/// This code and fixture are excluded from release builds and physical devices.
@MainActor enum ReaderTestLibrary {
    private static let sessionID: UUID? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-folio-test-session"), flag + 1 < arguments.count else { return nil }
        return UUID(uuidString: arguments[flag + 1])
    }()

    static let shelfDefaults: UserDefaults = {
        let defaults = UserDefaults(suiteName: "Folio-UIShelf-" + (sessionID ?? UUID()).uuidString)!
        if ProcessInfo.processInfo.arguments.contains("-folio-test-shelf-covers") {
            defaults.set("covers", forKey: "folio.shelf.layout")
        } else if ProcessInfo.processInfo.arguments.contains("-folio-test-shelf-list") {
            defaults.set("list", forKey: "folio.shelf.layout")
        }
        if let board = FolioQA.board {
            defaults.set(board == "B1" ? "list" : "covers", forKey: "folio.shelf.layout")
            defaults.set(true, forKey: "folio.pageTurnHaptics")
            if let id = FolioReviewFixtures.openBookID(for: board) {
                defaults.set(id, forKey: "folio.activeBook")
            }
        }
        return defaults
    }()

    static func reviewImportFiles(board: String) throws -> [URL] {
        try FolioReviewFixtures.importSamples(for: board)
    }

    static func importSamples() throws -> [URL] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-folio-test-rich-import") || args.contains("-folio-test-rich-txt") {
            try FileManager.default.createDirectory(at: root,withIntermediateDirectories:true)
            let file=root.appendingPathComponent(args.contains("-folio-test-rich-txt") ? "本地排版样本.txt" : "本地排版样本.md")
            let sample = "# 排版样本\n\n> **真正的引用**。\n\n| 数字 | 名称 |\n|---|---|\n| 3 | 三 |\n\n公式：$\\frac{1}{2}$。\n\n"
            try (sample+String(repeating:"连续阅读测试，检查后续页的定位与返回。\n\n",count:100)).write(to:file,atomically:true,encoding:.utf8)
            return [file]
        }
        return try ["甲","乙"].map { edition in
            let path = root.appendingPathComponent(edition)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            let file = path.appendingPathComponent("书页.txt")
            try "════ 第一卷 风 ════\n第1章 到站\n这是版本\(edition)的正文。".write(to: file, atomically: true, encoding: .utf8)
            return file
        }
    }

    static func make() -> Library {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Folio-UI-" + (sessionID ?? UUID()).uuidString, isDirectory: true)
        if sessionID != nil, FileManager.default.fileExists(atPath: root.appendingPathComponent("library.json").path) {
            return Library(root: root)
        }
        if let board = FolioQA.board {
            do { return try FolioReviewFixtures.make(in: root, board: board) }
            catch { preconditionFailure("Unable to construct Folio visual-review fixture: \(error)") }
        }
        let document: BookDocument
        let position: Int
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-folio-test-page-totals") {
            let first = String(repeating: "窗外的雨停了。她合上书，又翻开了下一页。\n", count: 450)
            let last = "这是第二章的最后一句。"
            position = 0
            document = BookDocument(text: first + last, chapters: [
                Chapter(start: 0, bodyStart: 0, number: "第一章", title: "长章", opensPage: true),
                Chapter(start: first.utf16.count, bodyStart: first.utf16.count, number: "第二章", title: "短章", opensPage: true)])
        } else if arguments.contains("-folio-test-long-directory") {
            var chapters: [Chapter] = []
            var text = ""
            var start = 0
            for index in 0..<90 {
                let body = "章节测试正文 \(index)。\n"
                chapters.append(Chapter(start: start, bodyStart: start, number: "", title: "目录章节 \(index)", opensPage: true))
                text += body
                start += body.utf16.count
            }
            document = BookDocument(text: text, chapters: chapters)
            position = chapters[45].start
        } else if arguments.contains("-folio-test-chapter-history") {
            let first = "前一章：这里没有在本机打开。\n"
            let second = "当前章：这句话很短，能完整显示在一页。\n"
            let third = "最后一章：这不是当前页。"
            position = first.utf16.count
            document = BookDocument(text: first + second + third, chapters: [
                Chapter(start: 0, bodyStart: 0, number: "", title: "未曾打开的前章", opensPage: true),
                Chapter(start: position, bodyStart: position, number: "", title: "本机打开的当前章", opensPage: true),
                Chapter(start: position + second.utf16.count, bodyStart: position + second.utf16.count,
                        number: "", title: "尚未打开的后章", opensPage: true)
            ])
        } else {
            let text = String(repeating: "窗外的雨停了。她合上书，又翻开了下一页。\n", count: 100)
            let chapter = Chapter(start: 0, bodyStart: 0, number: "", title: "试读章节", opensPage: false)
            document = BookDocument(text: text, chapters: [chapter])
            position = 0
        }
        let books: [Book]
        if arguments.contains("-folio-test-multi-shelf") {
            books = (0..<36).map { index in
                var book = Book(id: "fixture-\(index)", title: String(format: "Shelf %02d", index), author: "FolioTest",
                                format: .txt, length: document.text.utf16.count, position: position)
                book.opened = Date(timeIntervalSince1970: Double(36 - index))
                return book
            }
        } else {
            var item = Book(id: UUID().uuidString, title: "排版测试用书", author: "", format: .txt,
                            length: document.text.utf16.count, position: position)
            if arguments.contains("-folio-test-marks") {
                let source = document.text as NSString
                let pick = source.range(of: "窗外的雨停了")
                item.marks = [
                    ReadingMark(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, kind: .bookmark, offset: 0, quote: ""),
                    ReadingMark(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, kind: .bookmark, offset: 7, quote: "她合上书"),
                    ReadingMark(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, kind: .note, offset: pick.location,
                                length: pick.length, quote: source.substring(with: pick), note: "旧笔记")
                ]
            }
            books = [item]
        }
        do {
            let docs = root.appendingPathComponent("Books", isDirectory: true)
            try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(document)
            for book in books { try data.write(to: docs.appendingPathComponent(book.id + ".json")) }
            try JSONEncoder().encode(books).write(to: root.appendingPathComponent("library.json"))
        } catch {
            preconditionFailure("Unable to create isolated reader UI fixture: \(error)")
        }
        let library = Library(root: root)
        // The synthetic 976-byte test face lives in the UI-test runner bundle,
        // never in the application or published IPA.
        if arguments.contains("-folio-test-font-alias"),
           let raw = ProcessInfo.processInfo.environment["FOLIO_QA_FACE"],
           raw.count < 4_096, let data = Data(base64Encoded: raw) {
            let fixture = root.appendingPathComponent("qa-font.ttf")
            do {
                try data.write(to: fixture)
                _ = try library.importFont(fixture)
            } catch { preconditionFailure("Synthetic font fixture: \(error)") }
        }
        return library
    }
}
#endif
