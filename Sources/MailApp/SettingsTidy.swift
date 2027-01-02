import AppKit
import MailCore
import MailUI

extension SettingsView {
    func tidyPage(_ column: Column) {
        let text = model.text, page = model.tidyPage
        let count = page.inbox.formatted(.number)
        column.add(Paragraph.make(text.inboxHolds(count, page.inbox), size: 20, weight: .semibold))
        column.add(Paragraph.make(text.tidyKeeps, size: 13, color: Theme.ink2), gap: 6)

        let ages = MailModel.tidyAges
        let age = Segmented.make(ages.map(text.days), selected: ages.firstIndex(of: model.tidyAge) ?? 1) { [model] in model.setTidyAge(ages[$0]) }
        let old = page.older[model.tidyAge] ?? 0
        var rows = [row(text.olderThan, control: age)]
        if let run = model.tidying {
            rows.append(row(text.tidyRunning(run.done.formatted(.number), run.total.formatted(.number))))
        } else {
            let go = Buttons.make(text.archiveCount(old.formatted(.number)), symbol: "archivebox", kind: old > 0 ? .main : .normal) { [model] in model.tidyOld() }
            rows.append(row(text.tidyOnce, control: go))
        }
        column.add(group(rows), gap: 20)

        let after = MailModel.tidyAfter
        let auto = Segmented.make(after.map { $0.map(text.days) ?? text.off }, selected: after.firstIndex(of: page.settings.days) ?? 0) { [model] in
            model.setTidyAfter(after[$0])
        }
        column.add(group([row(text.tidyByItself, sub: text.tidyByItselfHint, control: auto)]), gap: 16)

        guard !page.senders.isEmpty else { return }
        column.add(Paragraph.make(text.whoFills, size: 12, weight: .semibold, color: Theme.ink2), gap: 28)
        column.add(group(page.senders.map(sender)), gap: 8)
    }

    private func sender(_ sender: InboxSender) -> Fixed {
        let text = model.text, name = sender.address.name.isEmpty ? sender.address.email : sender.address.name
        let face = model.avatar(sender.address), detail = "\(text.bundleCount(sender.threads))  ·  \(model.time(sender.latest))"
        let archive = Buttons.make(text.archive) { [model] in model.tidy(sender) }
        archive.setAccessibilityLabel("\(text.archive): \(name)")
        var buttons = [archive]
        if !model.hasArchiveRule(sender) {
            let always = Buttons.make(text.always, kind: .quiet) { [model] in model.alwaysArchive(sender) }
            always.toolTip = text.alwaysHint
            always.setAccessibilityLabel("\(text.alwaysHint): \(name)")
            buttons.insert(always, at: 0)
        }
        let width = buttons.reduce(0) { $0 + $1.frame.width + 4 }
        let row = Fixed.drawing(56) { bounds in
            Draw.avatar(face, in: NSRect(x: 12, y: 12, width: 32, height: 32))
            let room = bounds.width - 56 - width - 24
            Draw.text(name, in: NSRect(x: 56, y: 10, width: room, height: 18), font: Theme.font(13, .medium), color: Theme.ink)
            Draw.text(detail, in: NSRect(x: 56, y: 29, width: room, height: 17), font: Theme.font(12), color: Theme.ink2)
        }
        buttons.forEach(row.addSubview)
        row.onLayout = { bounds in
            var x = bounds.width - 12
            for button in buttons.reversed() {
                x -= button.frame.width
                button.frame.origin = NSPoint(x: x, y: 14)
                x -= 4
            }
        }
        return row
    }
}
