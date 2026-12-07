import Foundation
import CryptoKit

struct BookImportSource: Sendable {
    let filename: String
    let data: Data
    let format: BookFormat
    let digest: String

    init(filename: String, data: Data) throws {
        let name = URL(fileURLWithPath: filename).lastPathComponent
        guard let format = BookLoader.format(for: name) else { throw ImportError.unsupported }
        guard data.count <= BookLoader.fileLimit else { throw ImportError.tooLarge }
        self.filename = name
        self.format = format
        self.data = data
        digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

struct ImportOptions: Equatable, Sendable {
    var encoding = TextEncoding.automatic
    var rule = ChapterRule.automatic
    var pattern = ""
    var filterAds = false
}

struct PreparedBook: Sendable {
    let item: ImportedBook
    let encoding: TextEncoding?
    let report: ChapterReport?
    let encodingWarning: String?
    var needsReview: Bool { encodingWarning != nil || report?.needsReview == true }
    let removedAds: Int
    let cover: Data?

    var excerpt: String {
        let document = item.document
        let source = document.text as NSString
        let start = document.chapters.first?.bodyStart ?? 0
        let length = min(500, source.length - start)
        guard length > 0 else { return "" }
        return source.substring(with: source.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: length)))
    }
}

final class ImportFileAccess: @unchecked Sendable {
    let url: URL
    private let scoped: Bool

    init(_ url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if scoped { url.stopAccessingSecurityScopedResource() }
    }

    func read() throws -> Data {
        var data: Data?
        var coordinationError: NSError?
        var readError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinated in
            do {
                let values = try coordinated.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values.isRegularFile == true else { throw ImportError.unsupported }
                if let size = values.fileSize, size > BookLoader.fileLimit { throw ImportError.tooLarge }
                let content = try Data(contentsOf: coordinated)
                guard content.count <= BookLoader.fileLimit else { throw ImportError.tooLarge }
                data = content
            } catch { readError = error }
        }
        if let error = readError ?? coordinationError { throw error }
        guard let data else { throw ImportError.unsupported }
        return data
    }
}

enum ImportInput: Sendable {
    case file(ImportFileAccess)
    case entry(archive: ZIP, name: String, container: String)

    var label: String {
        switch self {
        case .file(let file): return file.url.lastPathComponent
        case .entry(_, let name, let container): return "\(container) / \(name)"
        }
    }

    func read() throws -> BookImportSource {
        try Task.checkCancellation()
        switch self {
        case .file(let file):
            return try BookImportSource(filename: file.url.lastPathComponent, data: file.read())
        case .entry(let archive, let name, _):
            return try BookImportSource(filename: name, data: archive.data(name, limit: BookLoader.fileLimit))
        }
    }
}

struct ImportBatch: Sendable {
    var inputs: [ImportInput] = []
    var failures: [ImportFailure] = []
}

struct ImportFailure: Identifiable, Sendable {
    enum Retry: Sendable { case file(ImportFileAccess), item(ImportInput) }

    let id = UUID()
    let name: String
    let message: String
    let retry: Retry?
}

enum BookLoader {
    static let fileLimit = 80 * 1_024 * 1_024

    static func format(for name: String) -> BookFormat? {
        let ext = (name as NSString).pathExtension.lowercased()
        return BookFormat(rawValue: ext == "markdown" ? "md" : ext)
    }

    static func batch(_ files: [ImportFileAccess]) throws -> ImportBatch {
        var batch = ImportBatch()
        for file in files {
            try Task.checkCancellation()
            let name = file.url.lastPathComponent
            do {
                if file.url.pathExtension.lowercased() == "zip" {
                    let archive = try openArchive(file)
                    let names = archive.regularFileNames.filter { format(for: $0) != nil }
                    guard !names.isEmpty else { throw ImportError.emptyArchive }
                    guard names.count <= 200 else { throw ImportError.archiveLimit }
                    var acceptedBytes = 0
                    for entry in names {
                        try Task.checkCancellation()
                        let input = ImportInput.entry(archive: archive, name: entry, container: name)
                        let bytes = try archive.size(of: entry)
                        if bytes > fileLimit {
                            batch.failures.append(ImportFailure(name: input.label, message: ImportIssue(ImportError.tooLarge).message,
                                                                retry: nil))
                        } else if bytes > 160 * 1_024 * 1_024 - acceptedBytes {
                            batch.failures.append(ImportFailure(name: input.label, message: ImportIssue(ImportError.archiveLimit).message,
                                                                retry: nil))
                        } else {
                            acceptedBytes += bytes
                            batch.inputs.append(input)
                        }
                    }
                } else if format(for: name) != nil {
                    batch.inputs.append(.file(file))
                } else {
                    throw ImportError.unsupported
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let issue = ImportIssue(error, name: name)
                batch.failures.append(ImportFailure(name: name, message: issue.message, retry: issue.canRetry ? .file(file) : nil))
            }
        }
        return batch
    }

    private static func openArchive(_ file: ImportFileAccess) throws -> ZIP {
        // Map a private snapshot so a batch of archives needn't retain their contents in memory.
        let location = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: location) }
        try file.read().write(to: location, options: .atomic)
        return try ZIP(Data(contentsOf: location, options: .alwaysMapped))
    }

    static func load(_ url: URL) throws -> ImportedBook {
        let source = try ImportInput.file(ImportFileAccess(url)).read()
        return try prepare(source).item
    }

    static func prepare(_ source: BookImportSource, options: ImportOptions = ImportOptions()) throws -> PreparedBook {
        try Task.checkCancellation()
        let timing = ReadingTrace.signposter.beginInterval("Prepare Import")
        defer { ReadingTrace.signposter.endInterval("Prepare Import", timing) }
        var title = (source.filename as NSString).deletingPathExtension
        var author = ""
        let document: BookDocument
        var encoding: TextEncoding?
        var report: ChapterReport?
        var encodingWarning: String?
        var removedAds = 0
        var cover: Data?
        switch source.format {
        case .epub:
            let publication = try EPUB.read(source.data)
            document = publication.document
            if !publication.title.isEmpty { title = publication.title }
            author = publication.author
            cover = publication.cover
        case .txt, .md:
            let decoded = try TextEncoding.decode(source.data, using: options.encoding)
            let preview = try TextImport.prepare(decoded.text, markdown: source.format == .md,
                                                 rule: options.rule, pattern: options.pattern, filterAds: options.filterAds)
            document = preview.document
            encoding = decoded.encoding
            encodingWarning = decoded.warning
            report = preview.scan.report
            removedAds = preview.removedAds
        }
        let book = Book(id: source.digest, title: title, author: author, format: source.format,
                        length: document.text.utf16.count, sourceDigest: source.digest)
        return PreparedBook(item: ImportedBook(book: book, document: document), encoding: encoding,
                            report: report, encodingWarning: encodingWarning, removedAds: removedAds, cover: cover)
    }
}

func prepareImportWork<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value) async throws -> Value {
    let task = Task.detached(priority: .userInitiated, operation: operation)
    return try await withTaskCancellationHandler {
        try await task.value
    } onCancel: {
        task.cancel()
    }
}
