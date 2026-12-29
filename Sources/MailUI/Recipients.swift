import Foundation
import MailCore

/// A recipient field: finished addresses are pills, the rest is still being typed.
public struct Recipients: Equatable, Sendable {
    public var pills: [Address] = []
    public var typed = ""

    public init() {}

    /// What a field holds when its text comes from a draft.
    public init(_ value: String) {
        let all = Address.list(from: value)
        pills = all.filter(\.isValid)
        typed = all.filter { !$0.isValid }.map(\.written).joined(separator: ", ")
    }

    /// The whole field as one string, as the draft takes it.
    public var value: String {
        (pills.map(\.written) + [typed]).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: ", ")
    }

    /// New text in the input. A separator after an address makes a pill of it.
    public mutating func type(_ text: String) {
        typed = text
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        // Inside quotes a comma is part of the name.
        guard let last = trimmed.last, ",;".contains(last), trimmed.filter({ $0 == "\"" }).count % 2 == 0 else { return }
        finish()
    }

    /// Leaving the field or pressing Return. Text that is no address stays as typed.
    public mutating func finish() {
        let all = Address.list(from: typed)
        guard !all.isEmpty, all.allSatisfy(\.isValid) else { return }
        for address in all where !pills.contains(where: { $0.email.lowercased() == address.email.lowercased() }) {
            pills.append(address)
        }
        typed = ""
    }

    /// Where the address being typed starts: after the last separator outside quotes.
    private var start: String.Index {
        var quoted = false, start = typed.startIndex
        for index in typed.indices {
            switch typed[index] {
            case "\"": quoted.toggle()
            case ",", ";": if !quoted { start = typed.index(after: index) }
            default: break
            }
        }
        return start
    }

    /// What completion looks for.
    public var query: String {
        String(typed[start...]).trimmingCharacters(in: CharacterSet(charactersIn: " \t\"<"))
    }

    /// A suggestion replaces what was being typed.
    public mutating func take(_ address: Address) {
        typed = String(typed[..<start]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;"))
        if !pills.contains(where: { $0.email.lowercased() == address.email.lowercased() }) { pills.append(address) }
    }

    public mutating func remove(_ index: Int) {
        guard pills.indices.contains(index) else { return }
        pills.remove(at: index)
    }
}
