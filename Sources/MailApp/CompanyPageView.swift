import AppKit
import MailCore
import MailUI

/// What stands beside the threads of a company while none is open: its people and its files.
extension ThreadPaneView {
    func add(_ page: CompanyPage, to column: Column) {
        let text = model.text
        column.add(Paragraph.make(Company.name(page.domain), size: 24, weight: .semibold))
        column.add(Paragraph.make(page.domain, size: 13, color: Theme.ink2), gap: 4)
        if !page.people.isEmpty {
            column.add(Paragraph.make(text.peopleTitle, size: 12, weight: .semibold, color: Theme.ink2), gap: 28)
            for (index, person) in page.people.prefix(8).enumerated() {
                let name = person.address.name.isEmpty ? person.address.email : person.address.name
                column.add(line(name, under: person.address.name.isEmpty ? "" : person.address.email, at: model.time(person.latest),
                                label: "\(text.newMessage): \(name)", avatar: model.avatar(person.address)) { [model] in
                    model.write(to: person.address)
                }, gap: index == 0 ? 6 : 0)
            }
        }
        column.add(Paragraph.make(text.filesTitle, size: 12, weight: .semibold, color: Theme.ink2), gap: 28)
        if page.files.isEmpty { column.add(Paragraph.make(text.noFiles, size: 13, color: Theme.ink2), gap: 8) }
        for (index, file) in page.files.prefix(12).enumerated() {
            let size = ByteCountFormatter.string(fromByteCount: Int64(file.attachment.size), countStyle: .file)
            let name = SafeFile.name(file.attachment.filename)
            column.add(line(name, under: size, at: model.time(file.date), label: "\(text.open): \(name)", avatar: nil) { [model] in
                model.openFile(file)
            }, gap: index == 0 ? 6 : 0)
        }
    }

    /// One row: what it is, a detail under it, and when it was last seen.
    private func line(_ title: String, under detail: String, at time: String, label: String, avatar: Avatar?,
                      action: @escaping () -> Void) -> Fixed {
        Fixed.make(52, label: label, action: action) { bounds in
            Theme.line.setFill()
            NSRect(x: 44, y: bounds.height - 1, width: bounds.width - 44, height: 1).fill()
            let icon = NSRect(x: 0, y: 10, width: 32, height: 32)
            if let avatar {
                Draw.avatar(avatar, in: icon)
            } else {
                Draw.box(icon, radius: 10, fill: Theme.f0)
                Draw.symbol("doc", in: icon, size: 13, color: Theme.ink2)
            }
            let width = Draw.width(time, Theme.font(12))
            Draw.text(time, in: NSRect(x: bounds.width - width, y: 8, width: width, height: 18), font: Theme.font(12), color: Theme.ink2)
            Draw.text(title, in: NSRect(x: 44, y: detail.isEmpty ? 17 : 8, width: bounds.width - 56 - width, height: 18),
                      font: Theme.font(13, .medium), color: Theme.ink)
            Draw.text(detail, in: NSRect(x: 44, y: 27, width: bounds.width - 44, height: 17), font: Theme.font(12), color: Theme.ink2)
        }
    }
}
