import XCTest
import WebKit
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
        await fulfillment(of: [wait], timeout: 20)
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

    @MainActor private final class Loaded: NSObject,WKNavigationDelegate {
        let done:XCTestExpectation
        init(_ e:XCTestExpectation){done=e}
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){done.fulfill()}
    }
}
