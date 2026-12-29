import Foundation
import MailCore

/// The list under a recipient field.
public struct Completion: Equatable, Sendable {
    public var field: Composer.Field
    /// What is being typed, and the addresses the field already has.
    var query: String
    var taken: [String]
    public var rows: [Address] = []
    /// Nil when Enter should keep what was typed.
    public var selected: Int?
}

/// Contacts in the order they are offered, ready to be matched.
struct ContactIndex {
    private struct Entry {
        var address: Address
        /// The name, the address, and the parts of both, folded.
        var keys: [String]
        var email: String
    }

    static let shown = 5
    private var entries: [Entry] = []

    init() {}

    /// People written to come first; then often and lately.
    init(_ contacts: [Contact], now: Date) {
        func score(_ c: Contact) -> Double {
            Double(c.count) / (1 + max(0, now.timeIntervalSince(c.last)) / (90 * 86400))
        }
        entries = contacts.map { ($0, score($0)) }.sorted { a, b in
            if a.0.written != b.0.written { return a.0.written }
            if a.1 != b.1 { return a.1 > b.1 }
            return a.0.address.email < b.0.address.email
        }.map { contact, _ in
            let name = Folding.fold(contact.address.name), email = Folding.fold(contact.address.email)
            let parts = (name + " " + email).split { !$0.isLetter && !$0.isNumber }.map(String.init)
            return Entry(address: contact.address, keys: [name, email] + parts, email: email)
        }
    }

    /// Every typed word starts some part of the name or address.
    func matches(_ query: String, without taken: [String]) -> [Address] {
        let typed = Folding.fold(query).trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return [] }
        let words = typed.split(separator: " ")
        let skip = Set(taken.map { $0.lowercased() })
        var found: [Address] = [], exact: Address?
        for entry in entries where !skip.contains(entry.address.email) {
            if entry.email == typed {
                exact = entry.address
            } else if found.count < Self.shown,
                      entry.keys.contains(where: { $0.hasPrefix(typed) })
                        || words.allSatisfy({ word in entry.keys.contains { $0.hasPrefix(word) } }) {
                found.append(entry.address)
            }
            if exact != nil && found.count == Self.shown { break }
        }
        return Array(((exact.map { [$0] } ?? []) + found).prefix(Self.shown))
    }
}

/// The contacts read for the message being written.
struct AddressBook {
    var draftID: String?
    var index = ContactIndex()
}

private final class Loaded: @unchecked Sendable {
    var index = ContactIndex()
}

extension MailModel {
    /// The typed part of a recipient field changed.
    public func complete(_ field: Composer.Field, _ query: String, taken: [String]) {
        guard composer != nil else { return }
        if query.isEmpty {
            composer?.completion = nil
            return
        }
        composer?.completion = Completion(field: field, query: query, taken: taken)
        match()
        loadContacts()
    }

    /// Read once for each message, off the main thread.
    private func loadContacts() {
        guard let id = composer?.draft.id, addressBook.draftID != id else { return }
        addressBook.draftID = id
        let loaded = Loaded(), store = store, date = now()
        background({ loaded.index = ContactIndex(try store.contacts(), now: date) }) { [weak self] error in
            guard let self, error == nil else { return }
            addressBook.index = loaded.index
            guard composer?.completion != nil else { return }
            match()
            onChange()
        }
    }

    private func match() {
        guard var next = composer?.completion else { return }
        next.rows = addressBook.index.matches(next.query, without: next.taken)
        next.selected = next.rows.isEmpty ? nil : 0
        // A finished address is not swapped for a longer one by Enter.
        let typed = Address(email: next.query)
        if typed.isValid && next.query.split(separator: "@").last?.contains(".") == true
            && next.rows.first?.email != next.query.lowercased() { next.selected = nil }
        composer?.completion = next
    }

    /// False when there is no list to move in.
    public func moveCompletion(_ step: Int) -> Bool {
        guard var next = composer?.completion, !next.rows.isEmpty else { return false }
        let count = next.rows.count
        next.selected = next.selected.map { ($0 + step + count) % count } ?? (step > 0 ? 0 : count - 1)
        composer?.completion = next
        return true
    }

    /// The row Enter, Tab or a click takes; the list closes.
    public func takeCompletion(_ row: Int? = nil) -> Address? {
        guard let list = composer?.completion, let index = row ?? list.selected, list.rows.indices.contains(index)
        else { return nil }
        composer?.completion = nil
        return list.rows[index]
    }

    /// True when a list was there to close.
    @discardableResult
    public func closeCompletion() -> Bool {
        let open = composer?.completion?.rows.isEmpty == false
        composer?.completion = nil
        return open
    }
}
