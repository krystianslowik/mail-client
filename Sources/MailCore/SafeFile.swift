import Foundation

/// Attachment names come from strangers.
public enum SafeFile {
    /// A plain file name: no path, no hidden file, no control or direction characters.
    public static func name(_ raw: String) -> String {
        let last = raw.split(whereSeparator: { "/\\:".contains($0) }).last.map(String.init) ?? ""
        var name = String(String.UnicodeScalarView(last.unicodeScalars.filter {
            // The zero width joiner holds emoji together; the other format characters can reorder a name.
            $0.value == 0x200D || ($0.properties.generalCategory != .control && $0.properties.generalCategory != .format)
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.utf8.count > 200 {
            let ext = (name as NSString).pathExtension
            var stem = (name as NSString).deletingPathExtension
            while stem.utf8.count > 180 { stem.removeLast() }
            name = ext.isEmpty || ext.count > 16 ? stem : "\(stem).\(ext)"
        }
        return name.isEmpty ? "attachment" : name
    }

    /// Opening such a file runs something; it is shown in the Finder instead.
    public static func runs(_ name: String) -> Bool {
        ["app", "command", "sh", "zsh", "bash", "tool", "pkg", "mpkg", "dmg", "scpt", "scptd", "applescript", "terminal",
         "workflow", "action", "jar", "py", "rb", "pl", "js", "jse", "exe", "bat", "cmd", "scr", "webloc", "inetloc",
         "fileloc", "url", "prefpane", "mobileconfig", "saver", "shortcut", "html", "htm", "svg",
         "webarchive", "xhtml", "xht", "shtml", "mht", "mhtml"]
            .contains((name as NSString).pathExtension.lowercased())
    }
}
