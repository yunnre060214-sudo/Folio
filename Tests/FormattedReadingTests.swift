import XCTest
import WebKit
import SwiftUI
import UIKit
@testable import Folio

final class FormattedReadingTests: XCTestCase {
    func testMarkdownSourceSurvivesImportWithRawHeadingOffsets() throws {
        let raw = "# 第一章 试读\r\n> **原文👩🏽‍🚀**。\r\n\r\n~~~swift\r\n# 不入目录\r\n第2章 不入目录\r\n~~~\r\n## 第二章 测试\r\n| A | B |\r\n|---|---|\r\n| 1 | 2 |"
        let doc = try TextImport.read(raw,markdown:true), source=doc.text as NSString
        XCTAssertTrue(source.isEqual(to:raw.replacingOccurrences(of:"\r\n",with:"\n")))
        XCTAssertEqual(doc.markupSource,true)
        XCTAssertEqual(doc.chapters.map(\.number),["第一章","第二章"])
        XCTAssertEqual(doc.chapters[1].start,source.range(of:"## 第二章").location)
        XCTAssertEqual(source.substring(with:doc.search(for:"**原文").first!.sourceRange),"**原文")
    }
    func testTXTGateDoesNotStealNovelsOrLiterals() throws {
        for s in ["价格 $10 或 $20，3 > 2，#话题，foo_bar。", "第1章 灯\n房门开了。\n第2章 桥\n另一段正文。", "A | B\n1. 开门。","~~~\n第1章 灯\n仍能分章。","票价 $10 和 $20"] {
            XCTAssertFalse(MarkdownSignals.detect(s as NSString),s)
        }
        for s in ["正文\n> 真正的引用", "配方：$x^2$。", "§§中间 § 符号§§".replacingOccurrences(of:"§",with:"\u{60}"),
                  "竖线\n|:---|---:|", "## 独立标题", #"结果 \(\sqrt{x}\)"#, "**强调**"] {
            XCTAssertTrue(MarkdownSignals.detect(s as NSString),s)
        }
        let raw="第1章 灯\n正文\n~~~txt\n第2章 样例\n~~~\n第3章 桥\n继续读。"
        let unclosed=try TextImport.read("~~~\n第1章 灯\n正文。\n第2章 桥\n正文。",markdown:false)
        XCTAssertEqual(unclosed.chapters.filter(\.opensPage).map(\.number),["第1章","第2章"])
        let d=try TextImport.read(raw,markdown:false)
        XCTAssertEqual(d.text,raw);XCTAssertEqual(d.chapters.map(\.number),["第1章","第3章"])
    }
    func testLegacyInlineMarksAndRichContinuationsKeepSource() throws {
        let json = #"{"text":"摘录👩🏽‍🚀","chapters":[{"start":0,"bodyStart":0,"number":"","title":"正文","opensPage":false}]}"#
        let d=try JSONDecoder().decode(BookDocument.self,from:Data(json.utf8))
        XCTAssertNil(d.markupSource);XCTAssertEqual(ReadingContent(d).document.text,"摘录👩🏽‍🚀")
        let raw="~~~swift\n"+String(repeating:"let z = \"标题与数学\"\n",count:3500)+"~~~\n恢复正文。"
        let code=try TextImport.read(raw,markdown:true), content=ReadingContent(code)
        XCTAssertTrue(code.chapters.allSatisfy { $0.start == 0 || $0.start >= (raw as NSString).range(of:"恢复正文").location })
        // Old books may already have an artificial boundary inside a fence or table.
        let cut = (raw as NSString).range(of:"let z",options:[],range:NSRange(location:30,length:300)).location
        var old = code
        old.chapters = [code.chapters[0],Chapter(start:cut,bodyStart:cut,number:"",title:"续",opensPage:false)]
        XCTAssertEqual(ReadingContent(old).markupCarry[cut],"~~~\n")
        XCTAssertTrue(content.markupDetected)
        let table="| 列一 | 列二 |\n|---|---|\n| 最初 | 行 |\n| 后面 | 行 |"
        let tableCut=(table as NSString).range(of:"| 后面").location
        let td=BookDocument(text:table,chapters:[Chapter(start:0,bodyStart:0,number:"",title:"正文",opensPage:false),
            Chapter(start:tableCut,bodyStart:tableCut,number:"",title:"续",opensPage:false)],markupSource:true)
        XCTAssertEqual(ReadingContent(td).markupCarry[tableCut],"| 列一 | 列二 |\n|---|---|\n")
        let slice=(raw as NSString).range(of:"恢复正文")
        XCTAssertEqual((code.text as NSString).substring(with:slice),"恢复正文")
        XCTAssertEqual((try JSONDecoder().decode(BookDocument.self,from:JSONEncoder().encode(code))).text,raw)
    }
    @MainActor
    func testShippedEngineRendersActualMathMLTablesAndVerbatimCodeInWebKit() async throws {
        let file=try XCTUnwrap(Bundle.main.url(forResource:"FolioMarkup",withExtension:"html"))
        let html=try String(contentsOf:file,encoding:.utf8)
        let view=WKWebView(frame:CGRect(x:0,y:0,width:360,height:520))
        let wait=expectation(description:"Bundled HTML loaded")
        let delegate=Loaded(wait);view.navigationDelegate=delegate
        view.loadHTMLString(html,baseURL:nil)
        await fulfillment(of:[wait],timeout:20)
        let markdown = #"""
        # 说明

        > **引用**与 $\frac{a_1}{\sqrt b}$。

        | 左 | 右 |
        |:---|---:|
        | A\|B | 2 |

        ~~~js
        # 原样保留 $x$
        ~~~

        \[
        \begin{pmatrix}1&2\\3&4\end{pmatrix}
        \]
        """#
        let observed=try await view.callAsyncJavaScript("""
        window.folio.load({text:source,token:'x',style:{size:'18px'}});
        return [document.querySelector('strong')?.textContent,document.querySelector('td')?.textContent,
                document.querySelector('pre code')?.textContent, String(document.querySelectorAll('math mfrac').length),
                String(document.querySelectorAll('math mtable').length)];
        """,arguments:["source":markdown],in:nil,contentWorld:.page)
        XCTAssertEqual(observed as? [String],["引用","A|B","# 原样保留 $x$","1","1"])
        withExtendedLifetime(delegate) {}
    }
    @MainActor
    func testBundledTypefaceAllowsOnlyOneImmutableGETResource() throws {
        let allowed = try XCTUnwrap(URL(string: FolioMarkupTypeface.address))
        XCTAssertTrue(FolioMarkupTypeface.accepts(URLRequest(url: allowed)))
        var method = URLRequest(url: allowed)
        method.httpMethod = "POST"
        XCTAssertFalse(FolioMarkupTypeface.accepts(method))
        for raw in [
            "folio-typeface://design/other.ttf", FolioMarkupTypeface.address + "?variant=2",
            FolioMarkupTypeface.address + "#other", "folio-typeface://other/reading-serif.ttf",
            "folio-typeface://design/%72eading-serif.ttf", "folio-typeface://design/a/../reading-serif.ttf",
            "https://example.org/reading-serif.ttf", "file:///tmp/reading-serif.ttf",
        ] {
            XCTAssertFalse(FolioMarkupTypeface.accepts(URLRequest(url: try XCTUnwrap(URL(string: raw)))), raw)
        }
    }

    @MainActor
    func testBundledSerifLoadsInOpaqueWebKitButOtherFontSourcesAreBlocked() async throws {
        let file = try XCTUnwrap(Bundle.main.url(forResource: "FolioMarkup", withExtension: "html"))
        let html = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(html.contains("default-src 'none'"))
        XCTAssertTrue(html.contains("connect-src 'none'; font-src folio-typeface:;"))
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(FolioMarkupTypeface(), forURLScheme: FolioMarkupTypeface.scheme)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 620), configuration: config)
        let wait = expectation(description: "Bundled HTML loaded")
        let delegate = Loaded(wait)
        view.navigationDelegate = delegate
        view.loadHTMLString(html, baseURL: nil)
        // The first WKWebView on a fresh simulator also starts WebKit's
        // processes. Give only this cold navigation extra time; the font
        // and security probes below are unchanged and still mandatory.
        await fulfillment(of: [wait], timeout: 45)
        let flags = try await view.callAsyncJavaScript("""
        const loaded = await document.fonts.load('500 19px "Folio Reading Serif"', '阅读');
        async function probe(url) {
            const restricted = new FontFace('UnapprovedFace', 'url(' + url + ')');
            try { await restricted.load(); return true; } catch { return false; }
        }
        return [loaded.length === 1 && loaded[0].status === 'loaded',
                await probe('folio-typeface://design/not-allowed.ttf'),
                await probe('https://example.org/not-allowed.ttf')];
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(flags as? [Bool], [true, false, false])
        withExtendedLifetime(delegate) {}
    }

    @MainActor
    func testColdFontDefersFirstLayoutAndUsesLatestReadingPositionAndTypography() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(FolioMarkupTypeface(), forURLScheme: FolioMarkupTypeface.scheme)
        config.userContentController.addUserScript(WKUserScript(source: """
        const nativeLoad = document.fonts.load.bind(document.fonts);
        const nativeTimer = window.setTimeout.bind(window);
        // Delay delivery but actually request the bundled typeface when released.
        document.fonts.load = (...args) => new Promise(resolve => {
            window.releaseColdTypeface = () => nativeLoad(...args).then(resolve).catch(() => resolve([]));
        });
        window.setTimeout = (fn, ms, ...args) => nativeTimer(fn, ms === 1500 ? 10000 : ms, ...args);
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 620), configuration: config)
        let source = ("# 停泊\n\n" + String(repeating: "最初的页面仍将安静地阅读。\n\n", count: 250)
                      + "最后一页，成书。") as NSString
        let target = source.range(of: "最后一页").location
        let key = RichMarkupView.Key(book: "cold-font", start: 0, end: source.length, revision: 0, prefix: "", mixed: false)
        var events: [(Int, NSRange)] = []
        let firstPage = expectation(description: "First real chapter layout after the font gate")
        func makeReader(offset: Int, size: String, command: RichMarkupView.Command? = nil) -> RichMarkupView {
            RichMarkupView(key: key, source: source, offset: offset, style: ["size": size], marks: [],
                           search: nil, command: command) { event in
                if case .page(let page, _, let range) = event {
                    events.append((page, range))
                    if events.count == 1 { firstPage.fulfill() }
                }
            }
        }
        let bridge = RichMarkupView.Bridge(makeReader(offset: 0, size: "17px"))
        view.configuration.userContentController.add(bridge, name: "folio")
        view.navigationDelegate = bridge
        defer {
            view.navigationDelegate = nil
            view.configuration.userContentController.removeScriptMessageHandler(forName: "folio")
        }
        bridge.boot(view)

        var fontGateStarted = false
        for _ in 0..<80 {
            let state = (try? await view.callAsyncJavaScript("return typeof window.releaseColdTypeface === 'function';",
                                                            arguments: [:], in: nil, contentWorld: .page)) as? Bool
            if state == true { fontGateStarted = true; break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(fontGateStarted, "Test must observe an actual cold gate before it sends the update.")
        XCTAssertTrue(events.isEmpty)
        if !fontGateStarted { return }
        bridge.owner = makeReader(offset: target, size: "28px", command: .init(action: "jump", number: target))
        bridge.update(view)
        let preLayout = try await view.callAsyncJavaScript("""
        return [document.querySelector('#article').children.length,
                getComputedStyle(document.querySelector('#article')).fontSize];
        """, arguments: [:], in: nil, contentWorld: .page)
        let before = try XCTUnwrap(preLayout as? [Any])
        XCTAssertEqual(before.first as? Int, 0)
        XCTAssertNotEqual(before.last as? String, "28px", "Do not send style or command to an unloaded chapter.")

        _ = try await view.callAsyncJavaScript("window.releaseColdTypeface(); return true;",
                                              arguments: [:], in: nil, contentWorld: .page)
        await fulfillment(of: [firstPage], timeout: 15)
        let initial = try XCTUnwrap(events.first)
        XCTAssertGreaterThan(initial.0, 1)
        XCTAssertLessThanOrEqual(initial.1.location, target)
        XCTAssertGreaterThan(NSMaxRange(initial.1), target)
        let after = try await view.callAsyncJavaScript("return getComputedStyle(document.querySelector('#article')).fontSize;",
                                                      arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(after as? String, "28px")
    }

    func testExcursionAndSourceReserveOnlyTheTallerVisibleAction() {
        for format: BookFormat in [.txt, .epub, .md] {
            let ordinary: CGFloat = format == .md ? 116 : 55
            XCTAssertEqual(ReaderActionFooter.reserve(format: format, buttonHeight: 52), ordinary)
            for height: CGFloat in [46, 78, 152] {
                let reserved = ReaderActionFooter.reserve(format: format, buttonHeight: 52, returnHeight: height)
                XCTAssertEqual(reserved, max(ordinary, 48 + height + 8))
            }
        }
        let measurement = ReaderActionFooter.Measurement(width: 375, scale: 1, height: 52)
        XCTAssertEqual(measurement.height(for: 375, scale: 1), 52)
        XCTAssertNil(measurement.height(for: 402, scale: 1))
        XCTAssertNil(measurement.height(for: 375, scale: 2))
    }

    @MainActor
    func testRawMarkdownPagesReserveMeasuredSwitchAndKeepCompleteUTF16TextAcrossSizes() throws {
        let cases: [(CGFloat, CGFloat, CGFloat, CGFloat, DynamicTypeSize, Double)] = [
            (375, 667, 20, 0, .large, 17),
            (402, 874, 62, 34, .large, 19),
            (375, 667, 20, 0, .accessibility3, 27),
            (440, 956, 62, 34, .accessibility5, 30),
        ]
        let raw = "# 第一章 读表\n\n" + String(repeating:
            "| 项数 | 四 |\n| --- | --- |\n| 和 | $10$ |\n\n" +
            "可定位的原文字素 📚👩🏽‍🚀 与 cafe\u{301}。\n\n", count: 13) +
            "# 第二章 回读\n\n" + String(repeating: "不重新编码原文，翻页后仍保留本段。\n\n", count: 13) +
            "最后一行原文结束。"
        let document = try TextImport.read(raw, markdown: true)
        let source = document.text as NSString
        XCTAssertEqual(document.chapters.count, 2)
        XCTAssertEqual(source as String, raw)

        for (width, fullHeight, top, bottom, type, bodySize) in cases {
            // Measure the production SwiftUI button, including its Dynamic Type wrapping,
            // using the same constrained width and no height clipping.
            let button = UIHostingController(rootView: MarkdownSourceSwitchControl(action: {})
                .environment(\.dynamicTypeSize, type))
            let measured = ceil(button.sizeThatFits(in: CGSize(width: width, height: fullHeight)).height)
            XCTAssertGreaterThanOrEqual(measured, 52, "\(width), \(type)")
            let height = fullHeight - top - bottom
            let switchTop = height - ReaderActionFooter.bottomOffset - measured
            let footer = ReaderActionFooter.reserve(format: .md, buttonHeight: measured)
            XCTAssertEqual(ReaderActionFooter.reserve(format: .txt, buttonHeight: measured), 55)
            XCTAssertEqual(ReaderActionFooter.reserve(format: .epub, buttonHeight: measured), 55)

            var settings = ReadingSettings.factory
            settings.size = bodySize
            settings.fontName = ReadingSettings.systemFontName
            settings.indent = .none
            settings.compactBlankLines = false
            let geometry = PageGeometry(width: width, height: height, topInset: top, bottomInset: bottom,
                                        settings: settings, footerSpace: footer, folioChrome: true)
            XCTAssertLessThanOrEqual(geometry.bodyBottom, switchTop - ReaderActionFooter.textGap)
            for chapterIndex in document.chapters.indices {
                let chapter = document.chapters[chapterIndex]
                let rawBody = document.bodyRange(at: chapterIndex, in: source)
                let layout = try Pagination(chapter: chapter, bodyRange: rawBody, source: source, geometry: geometry)
                XCTAssertEqual(layout.absoluteStart(of: 0), chapter.start)
                XCTAssertGreaterThan(layout.pages.count, 1)
                var previousEnd = rawBody.location
                var recovered = ""
                for index in layout.pages.indices {
                    let range = layout.sourceRange(of: index)
                    XCTAssertEqual(range.location, previousEnd, "Source offsets must join exactly across page turns.")
                    XCTAssertGreaterThan(range.length, 0)
                    XCTAssertEqual(source.rangeOfComposedCharacterSequence(at: range.location).location, range.location)
                    recovered += source.substring(with: range)
                    previousEnd = NSMaxRange(range)
                    let top = index == 0 ? layout.openingTop : layout.normalTop
                    let viewport = CGSize(width: geometry.bodyWidth, height: layout.bottom - top)
                    let text = layout.attributedPage(index, marks: [])
                    let host = ReadingPageView()
                    host.setPageSize(viewport)
                    XCTAssertEqual(host.visibleLength(of: text, height: viewport.height), text.length,
                                   "A page accepted by TextKit must be fully visible above the action.")
                    XCTAssertLessThanOrEqual(top + viewport.height, switchTop - ReaderActionFooter.textGap)
                }
                XCTAssertEqual(previousEnd, NSMaxRange(rawBody))
                XCTAssertEqual(recovered, source.substring(with: rawBody))
            }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    @MainActor
    func testSEMarkdownFixtureDoesNotTurnDecorativeEndSpaceIntoAPage() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try FolioReviewFixtures.make(in: folder, board: "I1")
        let id = FolioReviewFixtures.mathBookID
        let (content, _) = try await library.readingContent(id)
        let original = content.source as String
        let settings = library.readingSettings(for: id)
        let style = ["size": "\(settings.size)px",
                     "line": String(1.10 + settings.lineSpacing / settings.size),
                     "para": "\(settings.paragraphSpacing)px",
                     "left": "\(settings.leftMargin)px", "right": "\(settings.rightMargin)px"]

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let log = TestPageLog()
        config.userContentController.add(log, name: "folio")
        config.setURLSchemeHandler(FolioMarkupTypeface(), forURLScheme: FolioMarkupTypeface.scheme)
        // The SE's actual 375 x 667 screen reserves 99 points for the reader
        // header and 44 for the footer, leaving a 375 x 524 article viewport.
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 375, height: 524), configuration: config)
        let file = try XCTUnwrap(Bundle.main.url(forResource: "FolioMarkup", withExtension: "html"))
        let html = try String(contentsOf: file, encoding: .utf8)
        let loaded = expectation(description: "Bundled Markdown engine loaded")
        let delegate = Loaded(loaded)
        view.navigationDelegate = delegate
        defer {
            view.navigationDelegate = nil
            view.configuration.userContentController.removeScriptMessageHandler(forName: "folio")
        }
        view.loadHTMLString(html, baseURL: nil)
        await fulfillment(of: [loaded], timeout: 20)

        let initialInput: [String: Any] = ["token": "se", "text": original, "style": style]
        let metrics = try await view.callAsyncJavaScript("""
        const fonts = await document.fonts.load('500 19px "Folio Reading Serif"', '阅读');
        window.folio.load(input);
        const viewport = document.querySelector('#viewport');
        const link = document.querySelector('article a:last-of-type');
        return { font:fonts.length===1, height:viewport.clientHeight, bottom:link.getBoundingClientRect().bottom };
        """, arguments: ["input": initialInput], in: nil, contentWorld: .page)
        let measured = try XCTUnwrap(metrics as? [String: Any])
        XCTAssertEqual(measured["font"] as? Bool, true)
        XCTAssertEqual(measured["height"] as? Int, 524)
        XCTAssertLessThanOrEqual(try XCTUnwrap(measured["bottom"] as? Double), 524)
        let screen = try await log.waitFor("page", token: "se")
        XCTAssertEqual(screen["page"] as? Int, 1)
        XCTAssertEqual(screen["total"] as? Int, 1)
        XCTAssertEqual(screen["b"] as? Int, original.utf16.count)
        _ = try await view.callAsyncJavaScript("window.folio.step(1); return true;",
                                              arguments: [:], in: nil, contentWorld: .page)
        let chapter = try await log.waitFor("chapter", token: "se")
        XCTAssertEqual(chapter["direction"] as? Int, 1)

        let longer = original + "\n\n" + String(repeating: "📚额外文字必须翻到后续正文。", count: 15)
        let longerInput: [String: Any] = ["token": "long", "text": longer, "style": style]
        _ = try await view.callAsyncJavaScript("window.folio.load(input); return true;",
                                              arguments: ["input": longerInput],
                                              in: nil, contentWorld: .page)
        let head = try await log.waitFor("page", token: "long")
        XCTAssertGreaterThan(try XCTUnwrap(head["total"] as? Int), 1)
        XCTAssertLessThan(try XCTUnwrap(head["b"] as? Int), longer.utf16.count)
        log.clear()
        _ = try await view.callAsyncJavaScript("window.folio.step(1); return true;",
                                              arguments: [:], in: nil, contentWorld: .page)
        let next = try await log.waitFor("page", token: "long", page: 2)
        XCTAssertLessThanOrEqual(try XCTUnwrap(next["a"] as? Int), try XCTUnwrap(head["b"] as? Int))
        XCTAssertGreaterThan(try XCTUnwrap(next["b"] as? Int), try XCTUnwrap(head["b"] as? Int))
        withExtendedLifetime(delegate) {}
    }

    @MainActor
    private final class TestPageLog: NSObject, WKScriptMessageHandler {
        private var messages: [[String: Any]] = []

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.frameInfo.isMainFrame, let body = message.body as? [String: Any] { messages.append(body) }
        }

        func clear() { messages.removeAll() }

        func waitFor(_ kind: String, token: String, page: Int? = nil) async throws -> [String: Any] {
            for _ in 0..<100 {
                if let message = messages.first(where: {
                    $0["kind"] as? String == kind && $0["token"] as? String == token &&
                    (page == nil || $0["page"] as? Int == page)
                }) { return message }
                try await Task.sleep(for: .milliseconds(40))
            }
            return try XCTUnwrap(nil as [String: Any]?, "No \(kind) event for \(token) in real WebKit.")
        }
    }
    #endif

    @MainActor private final class Loaded: NSObject,WKNavigationDelegate {
        let done:XCTestExpectation
        init(_ e:XCTestExpectation){done=e}
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){done.fulfill()}
    }
}
