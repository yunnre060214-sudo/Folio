#if DEBUG && targetEnvironment(simulator)
import Foundation

/// A UI-test launch uses its own temporary shelf, never the application's stored books.
/// This code and fixture are excluded from release builds and physical devices.
@MainActor enum ReaderTestLibrary {
    static func make() -> Library {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Folio-UI-" + UUID().uuidString, isDirectory: true)
        let document: BookDocument
        let position: Int
        if ProcessInfo.processInfo.arguments.contains("-folio-test-chapter-history") {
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
        let book = Book(id: UUID().uuidString, title: "排版测试用书", author: "", format: .txt,
                        length: document.text.utf16.count, position: position)
        do {
            let docs = root.appendingPathComponent("Books", isDirectory: true)
            try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            try JSONEncoder().encode(document).write(to: docs.appendingPathComponent(book.id + ".json"))
            try JSONEncoder().encode([book]).write(to: root.appendingPathComponent("library.json"))
        } catch {
            preconditionFailure("Unable to create isolated reader UI fixture: \(error)")
        }
        return Library(root: root)
    }
}
#endif
