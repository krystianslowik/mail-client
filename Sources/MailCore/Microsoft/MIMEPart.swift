import Foundation

/// Takes one part out of a whole message as Graph hands it over. The message is untrusted: depth,
/// the number of parts and the size of what is taken are capped.
enum MIMEPart {
    static func calendar(_ message: Data) -> Data? {
        var left = 100
        return find([UInt8](message), depth: 0, left: &left)
    }

    private static func find(_ bytes: [UInt8], depth: Int, left: inout Int) -> Data? {
        left -= 1
        guard depth < 8, left >= 0 else { return nil }
        // Headers end at the first empty line.
        var at = 0, start = 0
        var lines: [String] = []
        while at < bytes.count, lines.count < 500 {
            guard bytes[at] == 10 else { at += 1; continue }
            var line = bytes[start..<at]
            if line.last == 13 { line = line.dropLast() }
            at += 1
            start = at
            if line.isEmpty { break }
            let text = String(decoding: line.prefix(2_000), as: UTF8.self)
            if (line.first == 32 || line.first == 9), !lines.isEmpty { lines[lines.count - 1] += text } else { lines.append(text) }
        }
        func header(_ name: String) -> String {
            let lead = name + ":"
            return lines.first { $0.lowercased().hasPrefix(lead) }
                .map { String($0.dropFirst(lead.count)).trimmingCharacters(in: .whitespaces) } ?? ""
        }
        let type = header("content-type")
        let mime = type.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
        let body = bytes[start...]
        if mime == "text/calendar" || mime == "application/ics" {
            let data = IMAPMIME.decode(Array(body), encoding: header("content-transfer-encoding").lowercased())
            return data.count <= ICalendar.sizeLimit ? data : nil
        }
        guard mime.hasPrefix("multipart/"),
              let name = type.range(of: "boundary=", options: .caseInsensitive) else { return nil }
        var boundary = type[name.upperBound...]
        boundary = boundary.first == "\"" ? boundary.dropFirst().prefix { $0 != "\"" } : boundary.prefix { $0 != ";" && $0 != " " }
        guard !boundary.isEmpty, boundary.utf8.count <= 200 else { return nil }
        let mark = Array("--\(boundary)".utf8)
        var from: Int?, line = start
        while line < bytes.count {
            let end = bytes[line...].firstIndex(of: 10) ?? bytes.count
            if bytes[line..<end].starts(with: mark) {
                if let from, let found = find(Array(bytes[from..<max(from, line)]), depth: depth + 1, left: &left) {
                    return found
                }
                from = min(end + 1, bytes.count)
            }
            line = end + 1
        }
        return nil
    }
}
