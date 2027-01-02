import Foundation
import MailCore

/// Renaming and deleting a label. Labels of one name are one thing in the window, so both are for
/// every account that has it.
extension MailModel {
    public func canEditLabel(_ name: String) -> Bool { (try? store.canEditLabel(name)) ?? false }

    public func askRename(_ name: String) {
        guard canEditLabel(name) else { return }
        labelEdited = name
        show(.renameLabel, query: name)
    }

    public func askDelete(_ name: String) {
        guard canEditLabel(name) else { return }
        labelEdited = name
        show(.deleteLabel)
    }

    var renameLabelEntries: [(OverlayRow, () -> Void)] {
        let name = overlayQuery.trimmingCharacters(in: .whitespaces)
        guard let old = labelEdited, !name.isEmpty, name != old,
              !name.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.allSatisfy(\.isWhitespace) }),
              !name.lowercased().hasPrefix(old.lowercased() + "/") else { return [] }
        // Another account may have it already, as after a rename that stopped half way; one account cannot have both.
        let holders = Set(((try? store.labelRefs(named: old)) ?? []).map(\.accountID))
        let taken = !MailLabel.sameName(name, old) && ((try? store.labelRefs(named: name)) ?? []).contains { holders.contains($0.accountID) }
        if taken { return [(OverlayRow(title: text.labelTaken(name)), {
            self.show(.renameLabel, query: name)
        })] }
        return [(OverlayRow(title: text.renameTo(name), shortcut: "↩"), {
            guard let refs = try? self.store.labelRefs(named: old, nested: true), !refs.isEmpty else { return }
            self.onEffect(.renameLabel(refs, from: old, to: name))
        })]
    }

    var deleteLabelTitle: String { text.deleteLabelQuestion(labelEdited ?? "") }

    /// Under the two answers: what it does cannot be taken back, so it is said before.
    var deleteLabelNote: String {
        guard let name = labelEdited else { return "" }
        let threads = (try? store.threadCount(named: name)) ?? 0, rules = (try? store.rules(using: name).filter(\.enabled).count) ?? 0
        return text.deleteLabelNote(threads) + (rules > 0 ? " " + text.rulesGoOff(rules) : "")
    }

    var deleteLabelEntries: [(OverlayRow, () -> Void)] {
        guard let name = labelEdited else { return [] }
        // Keeping it is what Enter does.
        return [(OverlayRow(title: text.keepLabel, shortcut: "1"), {}),
                (OverlayRow(title: text.deleteLabelForGood, shortcut: "2"), {
                    guard let refs = try? self.store.labelRefs(named: name), !refs.isEmpty else { return }
                    self.onEffect(.deleteLabel(refs, name: name))
                })]
    }

    /// Every account has the new name.
    public func labelRenamed(from old: String, to new: String) {
        attempt { try store.followRename(from: old, to: new) }
        if case .named(let shown) = mailbox {
            if MailLabel.sameName(shown, old) { mailbox = .named(new) }
            else if shown.lowercased().hasPrefix(old.lowercased() + "/") { mailbox = .named(new + shown.dropFirst(old.count)) }
        }
        if pendingSend == nil { toast = Toast(text: text.labelRenamed(new), canUndo: false) }
        reload()
    }

    public func labelDeleted(_ name: String) {
        if case .named(let shown) = mailbox, MailLabel.sameName(shown, name) { mailbox = .inbox }
        // Nothing before it can be undone into a label that is no more.
        keepingSend { toast = Toast(text: text.labelDeleted(name), canUndo: false) }
        reload()
    }
}
