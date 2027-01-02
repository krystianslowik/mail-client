import Foundation

extension Address {
    /// What a recipient field holds. Entries that are not addresses are kept, so nothing typed is lost;
    /// `isValid` tells them apart.
    public static func list(from text: String) -> [Address] {
        var items: [String] = [""]
        var quoted = false, angled = false
        for character in text {
            switch character {
            case "\"": quoted.toggle()
            case "<" where !quoted: angled = true
            case ">" where !quoted: angled = false
            case ",", ";", "\n":
                if !quoted && !angled { items.append(""); continue }
            default: break
            }
            items[items.count - 1].append(character)
        }
        return items.compactMap { item in
            let text = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return MIME.addresses(text).first ?? Address(email: text)
        }
    }

    /// A name from outside, without what could break out of a field or reorder what is read.
    public static func plainName(_ name: String) -> String {
        String(String.UnicodeScalarView(name.unicodeScalars.map { scalar in
            scalar.properties.generalCategory == .control || scalar.properties.isBidiControl ? " " : scalar
        })).trimmingCharacters(in: .whitespaces)
    }

    /// Who it is, for showing. A name that is itself an address may only repeat the real one: anyone can
    /// call themselves "billing@bank.example".
    public static func shown(_ name: String, _ email: String) -> String {
        let name = plainName(name)
        return name.isEmpty || name.contains("@") && name.lowercased() != email.lowercased() ? email : name
    }

    public var shown: String { Self.shown(name, email) }

    public var isValid: Bool {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty && !email.contains { $0.isWhitespace || "<>,;\"".contains($0) }
            && !email.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.isBidiControl }
    }

    /// How the address is written back into a field.
    public var written: String {
        guard !name.isEmpty else { return email }
        let shown = name.contains { ",;<>\"".contains($0) } ? "\"\(name.replacingOccurrences(of: "\"", with: "'"))\"" : name
        return "\(shown) <\(email)>"
    }
}
