import AppKit
import MailUI

extension ThreadPaneView {
    /// What an invitation says, with the answers Google put into it.
    func invitationCard(_ card: InviteCard, indent: CGFloat) -> any Sizing {
        let model = model
        let column = Column()
        column.insets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        if card.quiet {
            // One plain line, without a box: nothing here asks for anything.
            column.insets = NSEdgeInsets(top: 0, left: indent, bottom: 8, right: 0)
            column.add(Paragraph.make("\(card.state) · \(card.title) · \(card.when)", size: 12, color: Theme.ink2))
            return column
        }
        column.add(Paragraph.make(card.state, size: 12, weight: .semibold, color: Theme.ink2))
        column.add(Paragraph.make(card.title, size: 16, weight: .semibold,
                                  color: card.cancelled ? Theme.ink2 : Theme.ink), gap: 4)
        column.add(Paragraph.make(card.when, size: 13, color: card.cancelled ? Theme.ink2 : Theme.ink), gap: 8)
        for (index, line) in card.changes.enumerated() {
            column.add(Paragraph.make(line, size: 13, weight: .semibold, color: Theme.ink), gap: index == 0 ? 8 : 4)
        }
        if let comment = card.comment { column.add(Paragraph.make(comment, size: 13, color: Theme.ink), gap: 8) }
        for line in [card.repeats, card.place, card.organizer, card.guests, card.answered].compactMap({ $0 }) {
            column.add(Paragraph.make(line, size: 13, color: Theme.ink2), gap: 4)
        }
        var buttons = card.answers.map { answer in
            Buttons.make(answer.title) { model.openInvitationLink(answer.url) }
        }
        if let meeting = card.meeting {
            buttons.append(Buttons.make(model.text.joinMeeting, symbol: "video", kind: .main) {
                model.openInvitationLink(meeting)
            })
        }
        if card.answerInGmail {
            buttons.append(Buttons.make(model.text.answerInGmail, symbol: "arrow.up.forward", kind: .quiet) {
                model.openInGmail()
            })
        }
        if !buttons.isEmpty { column.add(Flow(buttons), gap: 12) }
        if !card.answers.isEmpty {
            column.add(Paragraph.make(model.text.opensGoogleCalendar, size: 11, color: Theme.ink2), gap: 8)
        }
        let outer = Column()
        outer.insets = NSEdgeInsets(top: 0, left: indent, bottom: 8, right: 0)
        outer.add(Boxed(column))
        return outer
    }
}
