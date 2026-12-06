import Foundation
import ImageIO
import UniformTypeIdentifiers

enum EPUB {
    struct Publication {
        let title: String
        let author: String
        let document: BookDocument
        let cover: Data?
    }

    struct Item {
        let href: String
        let properties: String
        let mediaType: String
    }

    struct Link {
        let href: String
        var title: String
    }

    static func read(_ bytes: Data) throws -> Publication {
        try Task.checkCancellation()
        let zip = try ZIP(bytes)
        if zip.contains("META-INF/rights.xml") { throw ImportError.protected }
        let container = ContainerXML()
        try parse(zip.data("META-INF/container.xml", limit: 512_000), with: container)
        guard let root = container.root, !root.isEmpty else { throw ImportError.epub }
        let package = PackageXML()
        try parse(zip.data(root, limit: 4_000_000), with: package)
        guard !package.spine.isEmpty, !package.fixedLayout else { throw ImportError.epub }

        var titles: [String: [Link]] = [:]
        let nav = package.items.values.first { $0.properties.split(separator: " ").contains("nav") }
        if let item = nav ?? package.spineNCX.flatMap({ package.items[$0] }) ??
            package.items.values.first(where: { $0.mediaType == "application/x-dtbncx+xml" }),
           let file = resolve(item.href, relativeTo: root) {
            let directory = NavigationXML(ncx: item.mediaType == "application/x-dtbncx+xml")
            if let navigation = try? zip.data(file.0), (try? parse(navigation, with: directory)) != nil {
                for link in directory.links {
                    guard !link.title.isEmpty, let target = resolve(link.href, relativeTo: file.0) else { continue }
                    titles[target.0, default: []].append(Link(href: target.1, title: link.title))
                }
            }
        }

        var text = ""
        var textLength = 0
        var chapters: [Chapter] = []
        var captions: [NSRange] = []
        var expandedBytes = 0
        guard package.spine.count <= 10_000 else { throw ImportError.tooLarge }
        for id in package.spine {
            try Task.checkCancellation()
            guard let item = package.items[id], let file = resolve(item.href, relativeTo: root),
                  item.mediaType.contains("html") else { continue }
            let remaining = 120 * 1_024 * 1_024 - expandedBytes
            let raw = try zip.data(file.0, limit: min(12 * 1_024 * 1_024, remaining))
            expandedBytes += raw.count
            let xhtml = ContentXML()
            try parse(raw, with: xhtml)
            let chapterText = xhtml.text
            let body = chapterText as NSString
            guard body.length > 0, !chapterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if !text.isEmpty {
                text += "\n\n"
                textLength += 2
            }

            var chapterStarts: [Int: String] = [:]
            let links = titles[file.0] ?? []
            for link in links {
                let offset = link.href.isEmpty ? 0 : xhtml.anchors[link.href]
                guard let offset, offset < body.length else { continue }
                if chapterStarts[offset] == nil { chapterStarts[offset] = link.title }
            }
            let firstHeading = xhtml.headings.first
            if chapterStarts[0] == nil {
                if let firstHeading, firstHeading.start <= 2,
                   chapterStarts.keys.contains(where: { $0 <= firstHeading.end }) {
                    let first = chapterStarts.keys.min()!
                    chapterStarts[0] = chapterStarts.removeValue(forKey: first)
                } else {
                    chapterStarts[0] = firstHeading?.title ?? "第\(chapters.count + 1)节"
                }
            }

            let starts = chapterStarts.keys.sorted()
            // Both the chapter starts and parsed heading starts are in source order.
            // For EPUBs with thousands of TOC links to one XHTML file, avoid rescanning
            // all preceding headings for every chapter.
            let headings = xhtml.headings
            var nextHeading = 0
            for (index, offset) in starts.enumerated() {
                try Task.checkCancellation()
                let next = index + 1 < starts.count ? starts[index + 1] : body.length
                let title = chapterStarts[offset]!
                var bodyStart = offset
                while nextHeading < headings.count && headings[nextHeading].start < offset {
                    nextHeading += 1
                }
                for heading in headings[nextHeading...] {
                    guard heading.start - offset <= 2 else { break }
                    guard heading.end <= next else { continue }
                    if heading.title == title || TextImport.heading(heading.title)?.0 == title ||
                        title.filter({ !$0.isWhitespace }) == heading.title.filter({ !$0.isWhitespace }) {
                        bodyStart = heading.end
                    }
                    break
                }
                while bodyStart < next && [10, 13, 32, 9, 0x3000].contains(body.character(at: bodyStart)) {
                    bodyStart += 1
                }
                let heading = TextImport.heading(title) ?? ("", title)
                chapters.append(Chapter(start: textLength + offset, bodyStart: textLength + bodyStart,
                                        number: heading.0, title: heading.1, opensPage: true))
            }
            for span in xhtml.captions {
                captions.append(NSRange(location: textLength + span.location, length: span.length))
            }
            text += chapterText
            textLength += body.length
        }
        guard !chapters.isEmpty else { throw ImportError.empty }
        try Task.checkCancellation()
        let cover = thumbnail(in: zip, package: package, root: root)
        try Task.checkCancellation()
        let source = text as NSString
        var complete = TextImport.addContinuations(chapters, in: source)
        // A caption can cross a synthetic continuation. Partition in source order, without
        // a full-spine scan per chapter or any changes to canonical text/annotation offsets.
        var cursor = 0
        for i in complete.indices {
            try Task.checkCancellation()
            let start = complete[i].bodyStart
            let end = i + 1 < complete.count ? complete[i + 1].start : source.length
            while cursor < captions.count && NSMaxRange(captions[cursor]) <= start { cursor += 1 }
            var j = cursor
            var spans: [NSRange] = []
            while j < captions.count && captions[j].location < end {
                let overlap = NSIntersectionRange(captions[j], NSRange(location: start, length: end - start))
                if overlap.length > 0 { spans.append(overlap) }
                j += 1
            }
            if !spans.isEmpty { complete[i].captionRanges = spans }
        }
        return Publication(title: package.title, author: package.author,
                           document: BookDocument(text: text, chapters: complete),
                           cover: cover)
    }

    private static func thumbnail(in zip: ZIP, package: PackageXML, root: String) -> Data? {
        let modern = package.items.values.first { $0.properties.split(separator: " ").contains("cover-image") }
        let legacy = package.coverID.flatMap { package.items[$0] }
        guard !Task.isCancelled, let cover = modern ?? legacy, cover.mediaType.hasPrefix("image/"),
              let path = resolve(cover.href, relativeTo: root)?.0,
              let bytes = try? zip.data(path, limit: 8 * 1_024 * 1_024),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(
                source, 0, [kCGImageSourceShouldCache: false] as CFDictionary
              ) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
              canDecodeCover(width: width, height: height), !Task.isCancelled,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 480
              ] as CFDictionary),
              let result = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? result as Data : nil
    }

    // A small compressed image can still advertise a huge decoded raster. The
    // optional shelf cover may be skipped; neither prose nor the original is dropped.
    static func canDecodeCover(width: Int, height: Int) -> Bool {
        let pixelBudget = 32 * 1_024 * 1_024
        return width > 0 && height > 0 && width <= 16_384 && height <= 16_384 && width <= pixelBudget / height
    }

    static func resolve(_ raw: String, relativeTo base: String) -> (String, String)? {
        let fields = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = fields.first else { return nil }
        let encoded = first.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let path = String(encoded).removingPercentEncoding ?? String(encoded)
        let fragment = fields.count > 1 ? String(fields[1]).removingPercentEncoding ?? String(fields[1]) : ""
        guard !path.contains(":"), !path.hasPrefix("/"), !path.contains("\\") else { return nil }
        if path.isEmpty { return (base, fragment) }
        var parts = base.split(separator: "/").dropLast().map(String.init)
        for part in path.split(separator: "/") {
            switch part {
            case ".": continue
            case "..":
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            default: parts.append(String(part))
            }
        }
        return (parts.joined(separator: "/"), fragment)
    }

    private static let entity = try! NSRegularExpression(pattern: #"&([a-zA-Z][a-zA-Z0-9]+);"#)
    private static let xmlEntityNames: Set<String> = ["amp", "lt", "gt", "quot", "apos"]
    private static let entities: [String: String] = [
        "nbsp": " ", "ensp": " ", "emsp": "　", "mdash": "—", "ndash": "–", "hellip": "…",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "middot": "·", "bull": "•",
        "copy": "©", "reg": "®", "trade": "™", "laquo": "«", "raquo": "»", "times": "×"
    ]

    private static func parse(_ input: Data, with delegate: XMLParserDelegate) throws {
        // EPUB files can declare a doctype, but their content doesn't need custom entities.
        let entityDeclaration = "<!ENTITY"
        for encoding: String.Encoding in [.utf8, .utf16LittleEndian, .utf16BigEndian] {
            if let marker = entityDeclaration.data(using: encoding), input.range(of: marker) != nil {
                throw ImportError.epub
            }
        }
        var data = input
        if let value = String(data: input, encoding: .utf8), value.contains("&") {
            let source = value as NSString
            let found = entity.matches(in: value, range: NSRange(location: 0, length: source.length))
            if found.contains(where: { !xmlEntityNames.contains(source.substring(with: $0.range(at: 1))) }) {
                let normalized = NSMutableString(string: value)
                for match in found.reversed() {
                    let name = source.substring(with: match.range(at: 1))
                    if !xmlEntityNames.contains(name) {
                        normalized.replaceCharacters(in: match.range, with: entities[name] ?? "&amp;\(name);")
                    }
                }
                data = Data((normalized as String).utf8)
            }
        }
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.externalEntityResolvingPolicy = .never
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        try Task.checkCancellation()
        let parsed = parser.parse()
        try Task.checkCancellation()
        guard parsed else { throw ImportError.epub }
    }
}

private func local(_ name: String) -> String {
    String(name.split(separator: ":").last ?? "").lowercased()
}

private final class ContainerXML: NSObject, XMLParserDelegate {
    var root: String?
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attrs: [String: String]) {
        if local(elementName) == "rootfile", root == nil { root = attrs["full-path"] }
    }
}

private final class PackageXML: NSObject, XMLParserDelegate {
    var items: [String: EPUB.Item] = [:]
    var spine: [String] = []
    var spineNCX: String?
    var title = ""
    var author = ""
    var fixedLayout = false
    var coverID: String?
    private var capture = ""
    private var buffer = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attrs: [String: String]) {
        switch local(elementName) {
        case "item":
            if let id = attrs["id"], let href = attrs["href"] {
                items[id] = EPUB.Item(href: href, properties: attrs["properties"] ?? "", mediaType: attrs["media-type"] ?? "")
            }
        case "spine": spineNCX = attrs["toc"]
        case "itemref":
            if let id = attrs["idref"] { spine.append(id) }
        case "title", "creator":
            capture = local(elementName)
            buffer = ""
        case "meta" where attrs["property"] == "rendition:layout":
            capture = "meta"
            buffer = ""
        case "meta" where attrs["name"]?.lowercased() == "cover":
            coverID = attrs["content"]
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !capture.isEmpty { buffer += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard capture == local(elementName) else { return }
        let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if capture == "title" && title.isEmpty { title = value }
        if capture == "creator" && author.isEmpty { author = value }
        if capture == "meta" && value == "pre-paginated" { fixedLayout = true }
        capture = ""
    }
}

private final class NavigationXML: NSObject, XMLParserDelegate {
    let ncx: Bool
    var links: [EPUB.Link] = []
    private var inTOC = false
    private var link: EPUB.Link?
    private var navPoints: [(href: String, label: String)] = []
    private var readingLabel = false

    init(ncx: Bool) { self.ncx = ncx }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attrs: [String: String]) {
        let tag = local(elementName)
        if ncx {
            if tag == "navpoint" { navPoints.append(("", "")) }
            if tag == "text", !navPoints.isEmpty { readingLabel = true }
            if tag == "content", !navPoints.isEmpty { navPoints[navPoints.count - 1].href = attrs["src"] ?? "" }
        } else {
            if tag == "nav" {
                inTOC = (attrs["epub:type"] ?? attrs["type"] ?? "").split(separator: " ").contains("toc") ||
                    attrs["role"] == "doc-toc"
            }
            if tag == "a", inTOC, let href = attrs["href"] { link = EPUB.Link(href: href, title: "") }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if ncx, readingLabel, !navPoints.isEmpty { navPoints[navPoints.count - 1].label += string }
        else if !ncx { link?.title += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let tag = local(elementName)
        if ncx {
            if tag == "text" { readingLabel = false }
            if tag == "navpoint", let point = navPoints.popLast(), !point.href.isEmpty {
                links.append(EPUB.Link(href: point.href, title: point.label.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        } else {
            if tag == "a", let current = link {
                links.append(EPUB.Link(href: current.href, title: current.title.trimmingCharacters(in: .whitespacesAndNewlines)))
                link = nil
            }
            if tag == "nav" { inTOC = false }
        }
    }
}

private final class ContentXML: NSObject, XMLParserDelegate {
    private let buffer = NSMutableString()
    var text: String { buffer as String }
    var anchors: [String: Int] = [:]
    var headings: [(start: Int, end: Int, title: String)] = []
    private var activeHeading: Int?
    private var captionStart: (depth: Int, offset: Int)?
    var captions: [NSRange] = []
    private var depth = 0
    private var ignoredAt: Int?
    private var inBody = false
    private var inPre = false
    private var pendingSpace = false
    private static let block: Set<String> = ["p", "div", "section", "article", "blockquote", "li", "tr", "pre", "header", "footer", "figure", "figcaption"]
    private static let heading: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
    private static let ignore: Set<String> = ["style", "script", "noscript", "rt", "rp", "svg", "iframe"]

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attrs: [String: String]) {
        guard !Task.isCancelled else { parser.abortParsing(); return }
        depth += 1
        let tag = local(elementName)
        if tag == "body" { inBody = true }
        guard inBody, ignoredAt == nil else { return }
        if Self.ignore.contains(tag) || attrs["hidden"] != nil {
            ignoredAt = depth
            return
        }
        if tag == "br" || tag == "hr" || Self.block.contains(tag) || Self.heading.contains(tag) { newLine() }
        if tag == "pre" { inPre = true }
        if tag == "figcaption", captionStart == nil { captionStart = (depth, buffer.length) }
        if let id = attrs["id"] ?? attrs["xml:id"] ?? (tag == "a" ? attrs["name"] : nil), anchors[id] == nil {
            anchors[id] = buffer.length
        }
        if Self.heading.contains(tag) { activeHeading = buffer.length }
        if tag == "img", let alt = attrs["alt"], !alt.isEmpty { append(alt) }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard !Task.isCancelled else { parser.abortParsing(); return }
        guard inBody, ignoredAt == nil else { return }
        if inPre { buffer.append(string) }
        else { append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard !Task.isCancelled else { parser.abortParsing(); return }
        defer { depth -= 1 }
        if let ignoredAt {
            if ignoredAt == depth { self.ignoredAt = nil }
            return
        }
        guard inBody else { return }
        let tag = local(elementName)
        if tag == "body" { inBody = false }
        if tag == "pre" { inPre = false }
        if tag == "figcaption", let start = captionStart, start.depth == depth {
            if buffer.length > start.offset {
                captions.append(NSRange(location: start.offset, length: buffer.length - start.offset))
            }
            captionStart = nil
        }
        if Self.heading.contains(tag), let start = activeHeading {
            let end = buffer.length
            let title = buffer.substring(with: NSRange(location: start, length: end - start))
            if !title.isEmpty { headings.append((start, end, title)) }
            activeHeading = nil
        }
        if Self.block.contains(tag) || Self.heading.contains(tag) { newLine() }
    }

    private func append(_ value: String) {
        var output = ""
        var hasTextOnLine = buffer.length > 0 && buffer.character(at: buffer.length - 1) != 10
        for scalar in value.unicodeScalars {
            if scalar == " " || scalar == "\n" || scalar == "\r" || scalar == "\t" {
                pendingSpace = hasTextOnLine
            } else {
                if pendingSpace { output.append(" ") }
                output.unicodeScalars.append(scalar)
                pendingSpace = false
                hasTextOnLine = true
            }
        }
        buffer.append(output)
    }

    private func newLine() {
        pendingSpace = false
        if buffer.length > 0, buffer.character(at: buffer.length - 1) != 10 { buffer.append("\n") }
    }
}
