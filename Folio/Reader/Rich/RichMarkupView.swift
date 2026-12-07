import SwiftUI
import WebKit

/// Only the immutable, bundled engine is executable. The book is a structured argument,
/// never interpolated into HTML/JavaScript. This view has no file read access or network base URL.
struct RichMarkupView: UIViewRepresentable {
    struct Key: Hashable {
        let book: String, start: Int, end: Int, revision: Int
        let prefix: String
        let mixed: Bool
    }
    struct Command: Equatable { var id = UUID(); var action: String; var number: Int }
    enum Event { case page(Int,Int,NSRange), selection(NSRange?), chapter(Int), chrome, link(URL), failed }
    let key: Key
    let source: NSString
    let offset: Int
    let style: [String:String]
    let marks: [[Int]]
    let search: [Int]?
    let command: Command?
    let onEvent: (Event) -> Void

    func makeCoordinator() -> Bridge { Bridge(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.dataDetectorTypes = []
        config.userContentController.add(context.coordinator, name: "folio")
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false; view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.allowsBackForwardNavigationGestures = false; view.allowsLinkPreview = false
        view.navigationDelegate = context.coordinator
        context.coordinator.boot(view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.owner = self
        context.coordinator.update(view)
    }
    static func dismantleUIView(_ view: WKWebView, coordinator: Bridge) {
        view.navigationDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "folio")
        view.stopLoading()
    }
    final class Bridge: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var owner: RichMarkupView
        private var ready = false, retries = 0
        private var sent: Key?
        private var sentStyle: [String:String] = [:], sentMarks: [[Int]] = []
        private var sentSearch: [Int]?, sentCommand: UUID?
        private var token = ""
        private static let engine: String? = {
            guard let url = Bundle.main.url(forResource: "FolioMarkup", withExtension: "html") else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }()
        init(_ owner: RichMarkupView) { self.owner = owner }

        func boot(_ view: WKWebView) {
            guard let html = Self.engine else { DispatchQueue.main.async { self.owner.onEvent(.failed) }; return }
            ready = false; sent = nil; token = UUID().uuidString
            view.loadHTMLString(html, baseURL: nil)
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready = true; update(webView) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if retries == 0 { retries += 1; boot(webView) } else { owner.onEvent(.failed) }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { owner.onEvent(.failed) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { owner.onEvent(.failed) }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let initial = action.targetFrame?.isMainFrame == true &&
                action.navigationType == .other && (action.request.url?.absoluteString == "about:blank" || action.request.url == nil)
            decisionHandler(initial ? .allow : .cancel)
        }
        private func js(_ view: WKWebView, _ script: String, _ args: [String:Any]) {
            let expected = token
            view.callAsyncJavaScript(script + "\nreturn true;", arguments: args, in: nil, in: .page) { [weak self] result in
                if case .failure = result, let self, self.token == expected, self.ready { self.owner.onEvent(.failed) }
            }
        }
        func update(_ view: WKWebView) {
            guard ready else { return }
            let o = owner, k = o.key
            guard k.start >= 0, k.end >= k.start, k.end <= o.source.length else { return }
            if sent != k {
                token = UUID().uuidString
                sent = k; sentStyle = o.style; sentMarks = o.marks; sentSearch = o.search; sentCommand = o.command?.id
                let range = NSRange(location:k.start,length:k.end-k.start)
                let args: [String:Any] = ["token":token,"text":o.source.substring(with:range),"base":k.start,
                    "prefix":k.prefix,"mixed":k.mixed,"offset":max(0,o.offset-k.start),"style":o.style,"marks":o.marks,
                    "search":(o.search as Any?) ?? NSNull()]
                js(view,"window.folio.load(input);",["input":args]); return
            }
            if sentStyle != o.style {
                sentStyle = o.style
                js(view,"window.folio.style(s);window.folio.jump(p);",["s":o.style,"p":max(0,o.offset-k.start)])
            }
            if sentMarks != o.marks || sentSearch != o.search {
                sentMarks = o.marks; sentSearch = o.search
                js(view,"window.folio.decorate(m,s);",["m":o.marks,"s":(o.search as Any?) ?? NSNull()])
            }
            if let c = o.command, sentCommand != c.id {
                sentCommand = c.id
                switch c.action {
                case "jump": js(view,"window.folio.jump(p);",["p":max(0,c.number-k.start)])
                case "step": js(view,"window.folio.step(d);",["d":c.number])
                case "clear": js(view,"window.folio.clearSelection();",[:])
                default: break
                }
            }
        }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let data=message.body as? [String:Any],
                  let t=data["token"] as? String, t == token, let k=sent, k == owner.key,
                  let kind=data["kind"] as? String else { return }
            func span() -> NSRange? {
                guard let a=data["a"] as? Int, let b=data["b"] as? Int,
                      a>=0, b>=a, b<=k.end-k.start else { return nil }
                return NSRange(location:k.start+a,length:b-a)
            }
            switch kind {
            case "page":
                if let p=data["page"] as? Int, let n=data["total"] as? Int, p>0, n>=p, let range=span() {
                    owner.onEvent(.page(p,n,range))
                }
            case "selection": owner.onEvent(.selection(span().flatMap { $0.length > 0 ? $0 : nil }))
            case "chapter": if let d=data["direction"] as? Int, d == -1 || d == 1 { owner.onEvent(.chapter(d)) }
            case "chrome": owner.onEvent(.chrome)
            case "link":
                if let raw=data["url"] as? String, raw.utf8.count<=4096, let url=URL(string:raw),
                   ["https","http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil, url.user == nil, url.password == nil { owner.onEvent(.link(url)) }
            default: break
            }
        }
    }
}

