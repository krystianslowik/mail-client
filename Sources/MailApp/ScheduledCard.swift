import AppKit
import MailCore
import MailUI

extension ThreadPaneView {
    /// What the mail asks for and by when, over the mail itself, where it can be checked.
    func endCard(_ end: LooseEnd) -> any Sizing {
        let due = end.due.map(model.dueText), pressing = model.isPressing(end.key)
        let ready = model.hasProposal(end.key)
        let title = end.action.isEmpty ? due ?? model.text.replyReady : end.action, detail = end.action.isEmpty ? nil : due
        var buttons = [Buttons.make(model.text.finish, key: "D") { [model] in model.finish() }]
        if ready { buttons.insert(Buttons.make(model.text.readReply, symbol: "text.alignleft", kind: .main) { [model] in model.openProposal() }, at: 0) }
        let taken = buttons.reduce(0) { $0 + $1.frame.width + 6 }
        let card = Fixed.drawing(detail == nil ? 48 : 60) { bounds in
            Draw.box(bounds, radius: 12, fill: Theme.line)
            Draw.box(bounds.insetBy(dx: 1, dy: 1), radius: 11, fill: Theme.page)
            let width = bounds.width - taken - 36
            Draw.text(title, in: NSRect(x: 16, y: detail == nil ? 15 : 11, width: width, height: 18), font: Theme.font(13, .semibold),
                      color: pressing && detail == nil ? Theme.danger : Theme.ink)
            if let detail {
                Draw.text(detail, in: NSRect(x: 16, y: 31, width: width, height: 17), font: Theme.font(12),
                          color: pressing ? Theme.danger : Theme.ink2)
            }
        }
        card.toolTip = title
        buttons.forEach(card.addSubview)
        card.onLayout = { bounds in
            var x = bounds.width - 10
            for button in buttons.reversed() {
                x -= button.frame.width
                button.frame.origin = NSPoint(x: x, y: (bounds.height - button.frame.height) / 2)
                x -= 6
            }
        }
        return card
    }

    /// A message waiting for its time: what it says, and what can still be done about it.
    func scheduledCard(_ draft: Draft) -> any Sizing {
        let model = model
        let column = Column()
        column.insets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        column.add(Paragraph.make(model.text.scheduledFor(model.due(draft.sendAt ?? Date())), size: 13, weight: .semibold))
        column.add(Paragraph.make(model.text.to(draft.recipients.map(\.written).joined(separator: ", ")),
                                  size: 12, color: Theme.ink2), gap: 6)
        if draft.workerJob != nil {
            column.add(Paragraph.make(model.text.heldByWorker, size: 12, color: Theme.ink2), gap: 4)
        }
        if model.workerSilent {
            column.add(Paragraph.make(model.text.workerSilentNote, size: 12, color: Theme.ink), gap: 4)
        }
        column.add(Paragraph.make(String(draft.body.prefix(2000)), size: 13), gap: 10)
        var buttons = [
            Buttons.make(model.text.editScheduled) { model.editScheduled() },
            Buttons.make(model.text.changeTime) { model.reschedule() },
            Buttons.make(model.text.sendNow, kind: .quiet) { model.sendScheduledNow() },
        ]
        if model.workerSilent {
            buttons.append(Buttons.make(model.text.takeBackAnyway, kind: .quiet) { model.reclaimScheduled() })
        }
        column.add(Flow(buttons), gap: 12)
        return Boxed(column)
    }

    /// A thread waiting for an answer, or back because none came.
    func followUpCard(_ wait: FollowUp) -> any Sizing {
        let model = model
        let column = Column()
        column.insets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        let fired = wait.firedAt != nil
        let title = fired ? model.text.noReplyYet : model.text.waitingUntil(model.due(wait.due))
        column.add(Paragraph.make(title, size: 13, weight: .semibold))
        column.add(Paragraph.make(model.text.waitingFor(wait.awaited.joined(separator: ", ")), size: 12,
                                  color: Theme.ink2), gap: 6)
        var buttons = fired ? [Buttons.make(model.text.writeFollowUp) { model.writeFollowUp() }] : []
        buttons.append(Buttons.make(model.text.waitLonger, kind: .quiet) { model.showFollowUp() })
        buttons.append(Buttons.make(model.text.stopWaiting, kind: .quiet) { model.stopWaiting() })
        column.add(Flow(buttons), gap: 12)
        return Boxed(column)
    }
}
