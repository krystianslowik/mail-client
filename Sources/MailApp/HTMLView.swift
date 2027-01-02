import AppKit
import MailUI
import WebKit

/// Renders untrusted mail HTML: no page scripts, no cookies, no remote loads, no navigation.
final class HTMLView: NSView, Sizing, WKNavigationDelegate {
    final class Web: WKWebView {
        /// The thread scrolls, not the message.
        override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    }

    private(set) var web: Web?
    /// Set to the height of the view this one replaces, so the thread does not jump.
    var contentHeight: CGFloat = 120
    private var loaded = false
    private var measuredWidth: CGFloat = 0
    private let html: String
    private let images: Bool
    /// Painted by its sender, as a newsletter is.
    let designed: Bool
    var onHeight: () -> Void = {}
    var onLink: (URL) -> Void = { _ in }
    private var pending: Task<Void, Never>?
    /// One store for all messages, so WebKit can share what it holds. Nothing reaches disk.
    private static let dataStore = WKWebsiteDataStore.nonPersistent()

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

    init(html: String, designed: Bool, images: Bool) {
        self.html = html
        self.images = images
        self.designed = designed
        super.init(frame: .zero)
    }

    /// A web view costs memory and a process, so only messages near the screen have one. It is
    /// made after a short pause, so holding J past a message makes none.
    func setNearScreen(_ near: Bool) {
        if !near {
            pending?.cancel()
            pending = nil
            web?.removeFromSuperview()
            web = nil
            loaded = false
            measuredWidth = 0
        } else if web == nil && pending == nil {
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                self?.load()
                self?.pending = nil
            }
        }
    }

    private func load() {
        guard let rules = Self.blockRules else { return }
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = Self.dataStore
        if !images { configuration.userContentController.add(rules) }
        let web = Web(frame: .zero, configuration: configuration)
        web.navigationDelegate = self
        // Written mail sits on the window itself.
        if !designed { web.setValue(false, forKey: "drawsBackground") }
        self.web = web
        addSubview(web)
        web.frame = bounds
        // Second line of defence.
        web.loadHTMLString(MailPage.document(html, designed: designed, remoteImages: images), baseURL: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    func height(for width: CGFloat) -> CGFloat { contentHeight }

    override func layout() {
        super.layout()
        web?.frame = bounds
        if loaded && !PaneHandle.dragging && abs(bounds.width - measuredWidth) > 0.5 { fit() }
    }

    /// Wide mail is scaled down to the column; then the height follows.
    private func fit() {
        guard let web, bounds.width > 0 else { return }
        let width = bounds.width
        measuredWidth = width
        web.pageZoom = 1
        // A short view lets scrollHeight shrink again.
        web.frame = NSRect(x: 0, y: 0, width: width, height: 10)
        web.evaluateJavaScript("document.documentElement.scrollWidth") { [weak self, weak web] value, _ in
            guard let self, let web, self.measuredWidth == width, let content = value as? Double else { return }
            let zoom = min(1, width / max(CGFloat(content), 1))
            web.pageZoom = zoom
            web.evaluateJavaScript("Math.max(document.body.getBoundingClientRect().bottom, document.body.scrollHeight)") { [weak self] value, _ in
                guard let self, self.measuredWidth == width, let bottom = value as? Double else { return }
                self.contentHeight = max(40, ceil(CGFloat(bottom) * zoom) + 8)
                self.web?.frame = NSRect(x: 0, y: 0, width: width, height: self.contentHeight)
                self.onHeight()
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.navigationType == .other, action.request.url?.absoluteString == "about:blank" { return .allow }
        if action.navigationType == .linkActivated, let url = action.request.url,
           ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            onLink(url)
        }
        return .cancel
    }

    /// The end of loading waits for every picture, and one server may never answer. What is there is
    /// measured before that.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        Task { [weak self, weak webView] in
            for pause in [250, 1000, 3000] {
                try? await Task.sleep(for: .milliseconds(pause))
                guard let self, let webView, webView === self.web, !self.loaded else { return }
                self.fit()
            }
        }
    }

    /// The system may end the process that draws it. A new one is made.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === web else { return }
        setNearScreen(false)
        setNearScreen(true)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Page scripts are off; the measuring is the app asking.
        loaded = true
        fit()
    }
}
