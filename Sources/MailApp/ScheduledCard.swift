import AppKit
import MailCore
import MailUI

extension ThreadPaneView {
    /// The day a mail gives, over the mail itself: it is read by the app, so it can be checked below.
    func dueCard(_ due: DueDate, key: ThreadKey) -> any Sizing {
        let model = model, title = model.dueText(due)
        let color = model.isPressing(key) ? Theme.danger : Theme.ink
        let column = Column()
        column.insets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        column.add(Paragraph.make(title, size: 13, weight: .semibold, color: color))
        column.add(Flow([Buttons.make(model.text.finish, kind: .quiet) { model.finish() }]), gap: 10)
        return Boxed(column)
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
