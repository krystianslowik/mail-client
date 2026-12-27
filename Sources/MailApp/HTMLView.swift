import AppKit
import WebKit

/// Renders untrusted mail HTML: no page scripts, no cookies, no remote loads, no navigation.
final class HTMLView: NSView, Sizing, WKNavigationDelegate {
    final class Web: WKWebView {
        /// The thread scrolls, not the message.
        override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    }

    private(set) var web: Web?
    private var contentHeight: CGFloat = 120
    private let html: String
    private let images: Bool
    var onHeight: () -> Void = {}
    var onLink: (URL) -> Void = { _ in }

    override var isFlipped: Bool { true }

    private static var blockRules: WKContentRuleList?

    /// Without the compiled rules no HTML is rendered.
    static func prepare() async {
        let blocked = ["^https?://", "^wss?://", "^ftp://", "^file://"]
        let rules = blocked.map { "{\"trigger\":{\"url-filter\":\"\($0)\"},\"action\":{\"type\":\"block\"}}" }
        blockRules = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "block-remote", encodedContentRuleList: "[" + rules.joined(separator: ",") + "]")
    }

    static var isAvailable: Bool { blockRules != nil }

    init(html: String, images: Bool) {
        self.html = html
        self.images = images
        super.init(frame: .zero)
        guard let rules = Self.blockRules else { return }
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        if !images { configuration.userContentController.add(rules) }
        let web = Web(frame: .zero, configuration: configuration)
        web.navigationDelegate = self
        self.web = web
        addSubview(web)
        // Second line of defence; a policy inside the mail can only tighten it.
        let source = images ? "https: data:" : "data:"
        let policy = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; img-src \(source)\">"
        web.loadHTMLString(policy + html, baseURL: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    func height(for width: CGFloat) -> CGFloat { contentHeight }

    override func layout() {
        super.layout()
        web?.frame = bounds
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.navigationType == .other, action.request.url?.absoluteString == "about:blank" { return .allow }
        if action.navigationType == .linkActivated, let url = action.request.url,
           ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            onLink(url)
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Page scripts are off; this is the app asking.
        webView.evaluateJavaScript("document.documentElement.scrollHeight") { [weak self] value, _ in
            guard let self, let height = value as? Double else { return }
            self.contentHeight = max(40, CGFloat(height))
            self.onHeight()
        }
    }
}
