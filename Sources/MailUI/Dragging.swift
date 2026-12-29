import MailCore

/// The last change of the list made by the user. `serial` tells a new one from a redraw.
public struct ListMove: Equatable, Sendable {
    /// The side a row leaves by.
    public enum Way: Equatable, Sendable { case left, right, none }

    public private(set) var serial = 0
    public private(set) var way = Way.none
    /// Taken back: the rows come in from `way`.
    public private(set) var returning = false

    mutating func note(_ way: Way) {
        serial += 1
        self.way = way
        returning = false
    }

    mutating func noteReturn() {
        serial += 1
        returning = true
    }
}

/// What letting go of a carried thread on a sidebar row does.
public enum Drop: Equatable, Sendable {
    /// Onto a label: the thread is filed there and leaves the inbox.
    case folder(String), label(String)
    /// Onto a label with ⌥: it only gets the label.
    case tag(String)
    case trash, spam, inbox, star
}

extension MailModel {
    /// What is carried when the row of `key` is dragged: all marked when it is one of them.
    public func carried(from key: ThreadKey) -> [ThreadKey] {
        guard !listsWriting, !key.isBundle, !key.threadID.hasPrefix("draft:"), threads.contains(where: { $0.key == key }) else { return [] }
        return marked.contains(key) ? threads.map(\.key).filter(marked.contains) : [key]
    }

    /// nil when the row takes no drop, or dropping there would change nothing.
    public func drop(on row: SidebarRow, of keys: [ThreadKey], copy: Bool = false) -> Drop? {
        let rows = threads.filter { keys.contains($0.key) }
        guard !rows.isEmpty, !listsWriting else { return nil }
        /// Every account has the label: making one first would act on whatever is selected later.
        func known(_ name: String) -> Bool {
            rows.allSatisfy { thread in (labels[thread.accountID] ?? []).contains { MailLabel.sameName($0.name, name) } }
        }
        func allHave(_ name: String) -> Bool {
            rows.allSatisfy { labelNames(of: $0).contains { MailLabel.sameName($0, name) } }
        }
        switch row.kind {
        case .folder, .label, .group:
            guard bin == nil, case .named(let name)? = row.target, known(name) else { return nil }
            if names(.folder).contains(where: { MailLabel.sameName($0, name) }) {
                if case .named(let shown) = mailbox, search == nil, MailLabel.sameName(shown, name) { return nil }
                return .folder(name)
            }
            if copy { return allHave(name) ? nil : .tag(name) }
            return allHave(name) && !rows.contains { $0.labelIDs.contains("INBOX") } ? nil : .label(name)
        case .mailbox(.trash):
            return rows.allSatisfy { bin(of: $0) == .trash } ? nil : .trash
        case .mailbox(.spam):
            return rows.contains { bin(of: $0) == nil } ? .spam : nil
        case .mailbox(.starred):
            return bin != nil || rows.allSatisfy { $0.labelIDs.contains("STARRED") } ? nil : .star
        case .mailbox(.inbox):
            return rows.allSatisfy { $0.labelIDs.contains("INBOX") } ? nil : .inbox
        default:
            return nil
        }
    }

    /// Like a swipe, it leaves the marks and the reading place elsewhere alone.
    public func drop(_ keys: [ThreadKey], on drop: Drop) {
        let present = threads.map(\.key).filter(keys.contains)
        guard let first = present.first else { return }
        let kept = marked
        if present.count > 1 {
            marked = Set(present)
        } else if !marked.contains(first) && (first != cursor || !marked.isEmpty) {
            marked = [first]
        }
        switch drop {
        case .folder(let name):
            perform({ self.text.moved(to: name, $0) }, way: .left) { try actions.move($0, toFolder: name) }
        case .label(let name):
            perform({ self.text.moved(to: name, $0) }, way: .left) { try actions.file($0, underLabel: name) }
        case .tag(let name):
            perform({ self.text.added(name, $0) }) { try actions.setLabel($0, name: name, on: true) }
        case .trash: trash()
        case .spam: reportSpam()
        case .inbox: if targetsBinned { restore() } else { bringBack() }
        case .star: perform({ self.text.starred($0) }) { try actions.star($0, on: true) }
        }
        if !kept.contains(first) {
            marked = kept
            onChange()
        }
    }
}
