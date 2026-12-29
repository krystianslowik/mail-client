/// Which company a sender writes from, when that says something about who they are.
public enum SenderDomain {
    /// Providers anyone can have an address at: their icon would tell nothing.
    static let open: Set<String> = [
        "gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com", "yahoo.com", "icloud.com",
        "me.com", "aol.com", "proton.me", "protonmail.com", "gmx.com", "gmx.de",
        "wp.pl", "o2.pl", "onet.pl", "op.pl", "interia.pl", "interia.eu", "gazeta.pl", "tlen.pl",
    ]

    /// The registrable part of the address's domain, so that no sender can ask for a name of their own
    /// making: nil for open providers, for the reader's own companies, and for anything odd.
    public static func of(_ email: String, own: [String] = []) -> String? {
        guard let domain = registrable(email), !open.contains(domain),
              !own.contains(where: { registrable($0) == domain }) else { return nil }
        return domain
    }

    private static func registrable(_ email: String) -> String? {
        guard let at = email.lastIndex(of: "@") else { return nil }
        let host = email[email.index(after: at)...].lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let safe = labels.allSatisfy { label in
            !label.isEmpty && label.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }
        }
        guard safe, labels.count >= 2, host.count <= 100, labels.last!.contains(where: \.isLetter) else { return nil }
        // "firma.com.pl", not "com.pl".
        let second = ["co", "com", "org", "net", "gov", "edu", "ac"]
        let count = labels.count > 2 && labels.last!.count == 2 && second.contains(String(labels[labels.count - 2])) ? 3 : 2
        return labels.suffix(count).joined(separator: ".")
    }
}
