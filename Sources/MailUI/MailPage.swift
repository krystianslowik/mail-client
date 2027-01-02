import Foundation

/// How mail HTML is dressed. A mail that paints no background of its own is written matter: it takes
/// the app's type and colours. A designed one keeps its own, on white.
public enum MailPage {
    public static func isDesigned(_ html: String) -> Bool {
        let painted = #"(?i)(?:bgcolor\s*=\s*["']?|background(?:-color|-image)?\s*:\s*)([^;"'>}]+)"#
        guard let pattern = try? NSRegularExpression(pattern: painted) else { return true }
        let blank = ["transparent", "none", "inherit", "initial", "white", "#fff", "#ffffff", "rgb(255,255,255)"]
        return pattern.matches(in: html, range: NSRange(html.startIndex..., in: html)).contains { match in
            guard let range = Range(match.range(at: 1), in: html) else { return false }
            let value = html[range].lowercased().replacingOccurrences(of: "!important", with: "")
                .filter { !$0.isWhitespace }
            return !blank.contains(value)
        }
    }

    /// The page as it is loaded. Our doctype comes first: anything before the mail's own would switch
    /// to quirks mode. A policy inside the mail can only tighten ours.
    public static func document(_ html: String, designed: Bool, remoteImages: Bool) -> String {
        // "preconnect" opens a connection although everything remote is blocked, and older systems let it.
        let html = html.replacingOccurrences(of: "<link", with: "<x-link", options: .caseInsensitive)
        let source = remoteImages ? "https: data:" : "data:"
        return "<!DOCTYPE html><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; "
            + "style-src 'unsafe-inline'; img-src \(source)\">" + style(designed: designed)
            + (designed ? html : unforced(html))
    }

    /// A written mail without `!important` in its styles: an inline one beats any stylesheet, and in
    /// the dark would leave its dark text on our dark paper. Only styles are touched, not the text.
    static func unforced(_ html: String) -> String {
        let styles = #"(?is)<style\b[^<>]*>.*?(?:</style>|$)|(?<=[\s"'/])style\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#
        guard html.range(of: "important", options: .caseInsensitive) != nil,
              let pattern = try? NSRegularExpression(pattern: styles) else { return html }
        // Put together piece by piece: a long mail has thousands of styles.
        var result = "", done = html.startIndex
        for match in pattern.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(match.range, in: html) else { continue }
            result += html[done..<range.lowerBound]
            result += html[range].replacingOccurrences(of: #"!(?:\s|/\*.*?\*/)*important"#, with: "",
                                                      options: [.regularExpression, .caseInsensitive])
            done = range.upperBound
        }
        return result + html[done...]
    }

    /// Whether blocking remote images leaves something out.
    public static func hasRemoteImages(_ html: String) -> Bool {
        let remote = #"(?i)(?:<img\b[^<>]*?\ssrc\s*+=\s*+["']?+|url\(\s*+["']?+|\sbackground\s*+=\s*+["']?+)\s*+(?:https?:)?//"#
        return html.range(of: remote, options: .regularExpression) != nil
    }

    /// A loose picture without a size is kept to the column. In a table cell the same rule would
    /// squeeze logos, so those are left alone.
    private static let loose = "img:not([width]):not([style*=\"width\"]):not(table img){max-width:100%}"

    /// The message is as tall as what is in it, since the thread is what scrolls. A mail that asks
    /// for the height of its window would be measured short and cut off. The selector outweighs the
    /// mail's own `html` and `body` rules.
    private static let ownHeight = "html:root,html:root body{height:auto!important;min-height:0!important;"
        + "max-height:none!important;overflow-y:visible!important}"

    /// Goes before the mail, so the mail's own rules win over the defaults.
    public static func style(designed: Bool) -> String {
        let type = "html{font:15px/1.55 -apple-system,system-ui,sans-serif}body{margin:0;overflow-wrap:break-word}"
            + "pre{white-space:pre-wrap}" + ownHeight
        if designed {
            return "<style>:root{color-scheme:light}\(type)html{background:#fff;color:#000}body{padding:12px}"
                + "\(loose)</style>"
        }
        // In the dark the mail's colours, chosen for white paper, would not be readable.
        // A phone photo must not shrink the whole mail when the page is fitted to the column.
        let pictures = "img:not(table img){max-width:100%}img[width]:not(table img){height:auto}"
        return "<style>:root{color-scheme:light dark}\(type)\(pictures)body{color:rgba(14,15,16,.9)}a{color:#86590f}"
            + "@media (prefers-color-scheme:dark){html{background:transparent!important}body,body *{color:rgba(255,255,255,.86)!important;"
            + "-webkit-text-fill-color:currentcolor!important;"
            + "background:transparent!important;border-color:rgba(255,255,255,.2)!important}"
            + "a,a *{color:#d9b56a!important}}</style>"
    }
}
