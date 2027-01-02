import Foundation
import MailCore

/// What the menu bar offers beyond the standard items. A new action is one case here.
public enum MenuCommand: Equatable, Sendable {
    case newMessage, reply, replyAll, forward, archive, finish, snooze, labels, moveToFolder, followUp
    case trash, spam, star, toggleRead
    case sidebar, search, shortcuts
    case reading(ReadingMode)
    case go(Mailbox)

    /// A closed window comes back for these; the rest are off until it does.
    public var opensWindow: Bool {
        switch self {
        case .newMessage, .shortcuts, .search, .go: true
        default: false
        }
    }
}

extension MailModel {
    public func title(_ command: MenuCommand) -> String {
        switch command {
        case .newMessage: text.newMessage
        case .reply: text.reply
        case .replyAll: text.replyAll
        case .forward: text.forward
        case .archive: text.archive
        case .finish: text.finish
        case .snooze: text.snooze + "…"
        case .followUp: text.remindMe
        case .labels: text.labels + "…"
        case .moveToFolder: text.moveToFolder + "…"
        case .trash: targetsBin == .trash ? text.restore : text.trashAction
        case .spam: targetsBin == .spam ? text.notSpam : text.reportSpam
        case .star: targetsStarred ? text.unstar : text.star
        case .toggleRead: targetsUnread ? text.markRead : text.markUnread
        case .sidebar: text.toggleSidebar
        case .search: text.searchMail
        case .shortcuts: text.keyboardShortcuts
        case .reading(let mode): text.openMailAs(mode)
        case .go(let box): mailboxTitle(box)
        }
    }

    private func mailboxTitle(_ box: Mailbox) -> String {
        switch box {
        case .inbox: text.inbox
        case .sent: text.sent
        case .drafts: text.drafts
        case .snoozed: text.snoozedTitle
        case .scheduled: text.scheduledTitle
        case .followUps: text.followUpsTitle
        case .looseEnds: text.looseEndsTitle
        case .company(let domain): Company.name(domain)
        case .named(let name): name
        case .split(let id): splitName(id)
        case .review: text.reviewTitle
        case .starred: text.starredTitle
        case .allMail: text.allMail
        case .spam: text.spamTitle
        case .trash: text.trashTitle
        }
    }

    /// The single key that does the same. The menu only shows it: as a key equivalent it would be
    /// taken from text fields.
    public func keyHint(_ command: MenuCommand) -> String? {
        switch command {
        case .reply: "R"
        case .replyAll: "A"
        case .forward: "F"
        case .archive: "E"
        case .finish: "D"
        case .snooze: "H"
        case .followUp: "W"
        case .labels: "L"
        case .moveToFolder: "V"
        case .trash: "#"
        case .spam: "!"
        case .star: "*"
        case .toggleRead: "U"
        case .sidebar: "["
        case .search: "/"
        case .shortcuts: "?"
        default: nil
        }
    }

    public func isEnabled(_ command: MenuCommand) -> Bool {
        // Like the mail keys: not while something else is in front of the list.
        let mail = composer == nil && overlay == nil && settings == nil && editor == nil && !firstRun
        return switch command {
        case .newMessage, .search, .go: !accounts.isEmpty
        case .reply, .replyAll, .forward:
            mail && current != nil && marked.isEmpty && messages.contains { !$0.labelIDs.contains("DRAFT") }
        case .archive: mail && !targets.isEmpty && targetsCan(.archive)
        case .finish: mail && canFinish
        case .labels, .moveToFolder: mail && !targets.isEmpty && bin == nil
        case .trash, .toggleRead: mail && !targets.isEmpty && !listsWriting
        case .spam: mail && !targets.isEmpty && !listsWriting && !onBundle && targetsBin != .trash && targetsCan(.spam)
        case .star: mail && !targets.isEmpty && !onBundle && !listsWriting && bin == nil && targetsCan(.star)
        case .snooze: mail && bin == nil && targetsCan(.archive) && targets.contains { !$0.threadID.hasPrefix("draft:") }
        case .followUp: mail && bin == nil && !listsWriting && targets.contains { !$0.threadID.hasPrefix("draft:") }
        case .sidebar, .shortcuts, .reading: true
        }
    }

    public func isChecked(_ command: MenuCommand) -> Bool {
        switch command {
        case .reading(let mode): reading == mode
        case .go(let box):
            // With splits the inbox is shown as one of them.
            search == nil && (mailbox == box || (box == .inbox && isSplit))
        default: false
        }
    }

    private var isSplit: Bool {
        if case .split = mailbox { true } else { false }
    }

    public func run(_ command: MenuCommand) {
        guard isEnabled(command) else { return }
        if overlay != nil { closeOverlay() }
        switch command {
        case .newMessage: compose()
        case .reply: reply()
        case .replyAll: replyAll()
        case .forward: forward()
        case .archive: archive()
        case .finish: finish()
        case .snooze: showSnooze()
        case .followUp: showFollowUp()
        case .labels: show(.labels)
        case .moveToFolder: show(.folders)
        case .trash: trash()
        case .spam: reportSpam()
        case .star: toggleStar()
        case .toggleRead: toggleRead()
        case .sidebar: toggleSidebar()
        case .search: startSearch()
        case .shortcuts: show(.shortcuts)
        case .reading(let mode): setReading(mode)
        case .go(let box): go(to: box)
        }
    }

    /// The number on the Dock icon.
    public var badge: String? {
        dockBadge && totalUnread > 0 ? "\(totalUnread)" : nil
    }

    public func setDockBadge(_ value: Bool) {
        dockBadge = value
        savePreferences()
    }

    /// Every key the app answers to, for the sheet and the settings.
    public var shortcutRows: [OverlayRow] {
        [(text.nextThread, "J  ↓"), (text.previousThread, "K  ↑"), (text.openThread, "↩"), (text.back, "Esc"),
         (text.expandThread, "O"), (text.mark, "X"),
         (text.expandBundle, "␣  →  ←"), (text.bundleSender, "B"), (text.companyOfThread, "G"), (text.archive, "E"), (text.finish, "D"), (text.snooze, "H"),
         (text.remindMe, "W"),
         (text.moveToFolder, "V"), (text.labels, "L"),
         (text.trashAction, "#  ⌫"), (text.reportSpam, "!"), (text.star, "*"), (text.readToggle, "U"),
         (text.menuSelectAll, "⌘A"), (text.undo, "Z  ⌘Z"), (text.summarize, "S"),
         (text.newMessage, "C  ⌘N"), (text.reply, "R"), (text.replyAll, "A"), (text.forward, "F"),
         (text.snippetsTitle, ";  ⌘K"), (text.nextBlank, "⇥"), (text.send, "⌘↩"), (text.sendLater, "⌘⇧↩"), (text.writeWithAI, "⌘J"), (text.searchMail, "/"),
         (text.toggleSidebar, "["), (text.commands, "⌘K"), (text.refresh, "⌘R"), (text.settings, "⌘,"),
         (text.keyboardShortcuts, "?")]
            .map { OverlayRow(title: $0.0, shortcut: $0.1) }
    }
}
