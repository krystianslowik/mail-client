import AppKit
import MailCore
import MailUI

extension SettingsView {
    func snippetsPage(_ column: Column) {
        let text = model.text
        let name = field(model.myName, placeholder: model.systemName, label: text.snippetMyName) { [model] value in
            model.setMyName(value)
        } done: {}
        column.add(Paragraph.make(text.snippetHint, size: 13, color: Theme.ink2))
        column.add(group([row(text.snippetMyName, control: name)]), gap: 12)
        let edited = model.editedSnippet
        let rows = model.snippets.map { snippet -> Fixed in
            let selected = snippet.id == edited?.id
            return Fixed.make(32, label: ";" + snippet.trigger, action: { [model] in model.selectSnippet(snippet.id) }) { [model] bounds in
                // Read as it is drawn, so a name being typed shows without rebuilding the page.
                guard let now = model.snippets.first(where: { $0.id == snippet.id }) else { return }
                if selected { Draw.box(bounds.insetBy(dx: 2, dy: 2), radius: 8, fill: Theme.f1) }
                Draw.text(";" + now.trigger, in: NSRect(x: 12, y: 0, width: 160, height: bounds.height),
                          font: Theme.font(13, .semibold), color: Theme.ink)
                Draw.text(now.body.split(whereSeparator: \.isNewline).joined(separator: " "),
                          in: NSRect(x: 180, y: 0, width: max(0, bounds.width - 192), height: bounds.height),
                          font: Theme.font(12), color: Theme.ink2)
            }
        }
        if !rows.isEmpty { column.add(group(rows), gap: 16) }
        column.add(buttonRow([Buttons.make(text.snippetNew, key: "N") { [model] in model.newSnippet() }]
            + (edited == nil ? [] : [Buttons.make(text.remove, key: "⌫", kind: .quiet) { [model] in model.deleteSnippet() }])),
                   gap: 12)
        guard let edited else { return }
        let redraw: () -> Void = { rows.forEach { $0.needsDisplay = true } }
        let title = field(edited.name, placeholder: text.snippetName, label: text.snippetName) { [model] value in
            model.updateSnippet(edited.id, name: value)
            redraw()
        } done: {}
        let body = snippetEditor ?? SignatureEditor()
        snippetEditor = body
        if body.textView.string != edited.body { body.textView.string = edited.body }
        body.textView.setAccessibilityLabel(text.snippetBody)
        body.changed = { [model] value in
            model.updateSnippet(edited.id, body: value)
            redraw()
        }
        title.nextKeyView = body.textView
        snippetName = title
        column.add(group([row(text.snippetName, control: title)]), gap: 16)
        column.add(body, gap: 8)
    }

    /// Enter and Esc from the keyboard: into the name of the snippet, and back out to the list.
    func focusSnippet() {
        if snippetFocus.edits != model.snippetEdits, let snippetName { window?.makeFirstResponder(snippetName) }
        else if snippetFocus.leaves != model.snippetLeaves { window?.makeFirstResponder(nil) }
        snippetFocus = (model.snippetEdits, model.snippetLeaves)
    }
}
