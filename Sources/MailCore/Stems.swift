/// Tells cheaply whether any word of a text begins with one of these, so that the expressions that
/// read a mail closely run only where they can find something. One pass over the bytes.
struct Stems: Sendable {
    private let byFirst: [[[UInt8]]]

    init(_ stems: String) {
        var table = [[[UInt8]]](repeating: [], count: 256)
        for stem in stems.split(separator: "|") {
            let bytes = Array(stem.utf8)
            table[Int(bytes[0])].append(bytes)
        }
        byFirst = table
    }

    /// A dash, a quotation mark or a hard space is no letter, so a word may begin after it.
    /// `text` is folded: small letters without accents.
    func begin(in text: String) -> Bool {
        var text = text
        return text.withUTF8 { bytes in
            var inside = false
            for index in bytes.indices {
                let byte = bytes[index]
                let letter = byte >= 97 && byte <= 122 || byte >= 48 && byte <= 57
                defer { inside = letter }
                guard letter && !inside else { continue }
                for stem in byFirst[Int(byte)] where index + stem.count <= bytes.count {
                    var at = 1
                    while at < stem.count && bytes[index + at] == stem[at] { at += 1 }
                    if at == stem.count { return true }
                }
            }
            return false
        }
    }
}
