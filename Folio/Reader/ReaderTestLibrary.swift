#if DEBUG && targetEnvironment(simulator)
import Foundation

/// A UI-test launch uses its own temporary shelf, never the application's stored books.
/// This code and fixture are excluded from release builds and physical devices.
@MainActor enum ReaderTestLibrary {
    static func make() -> Library {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Folio-UI-" + UUID().uuidString, isDirectory: true)
        var text = String(repeating: "窗外的雨停了。她合上书，又翻开了下一页。\n", count: 100)
        var chapters = [Chapter(start: 0, bodyStart: 0, number: "", title: "试读章节", opensPage: false)]
        if ProcessInfo.processInfo.arguments.contains("-folio-test-reading-coverage") {
            for (title, body) in [("可跳过的章节", "这是第二章的正文。"), ("单页章节", "这是第三章的正文。")] {
                let start = text.utf16.count
                chapters.append(Chapter(start: start, bodyStart: start, number: "", title: title, opensPage: false))
                text += body + "\n"
            }
        }
        let document = BookDocument(text: text, chapters: chapters)
        let book = Book(id: UUID().uuidString, title: "排版测试用书", author: "", format: .txt, length: text.utf16.count)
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
