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

    /// Goes before the mail, so the mail's own rules win over the defaults.
    public static func style(designed: Bool) -> String {
        let type = "html{font:15px/1.55 -apple-system,system-ui,sans-serif}body{margin:0;overflow-wrap:break-word}"
            + "pre{white-space:pre-wrap}"
        if designed {
            return "<style>:root{color-scheme:light}\(type)html{background:#fff;color:#000}body{padding:12px}</style>"
        }
        // In the dark the mail's colours, chosen for white paper, would not be readable.
        return "<style>:root{color-scheme:light dark}\(type)body{color:rgba(14,15,16,.9)}"
            + "@media (prefers-color-scheme:dark){body,body *{color:rgba(255,255,255,.86)!important;"
            + "background:transparent!important;border-color:rgba(255,255,255,.2)!important}"
            + "a,a *{color:#d9b56a!important}}</style>"
    }
}
