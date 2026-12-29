import AppKit
import MailCore
import MailUI

/// Snippets in the body of the composer: the list under the caret, Tab between blanks, and the
/// changes the model asks for, made through the text view so that they can be undone.
@MainActor
final class ComposerSnippets {
    private let model: MailModel
    private unowned let host: NSView
    private let textView: NSTextView
    private let scroll: NSView
    private let list = SuggestionList()
    private var draft: String?
    private var applied = 0
    private var covered = false

    init(model: MailModel, host: NSView, textView: NSTextView, scroll: NSView) {
        self.model = model
        self.host = host
        self.textView = textView
        self.scroll = scroll
        list.isHidden = true
        list.picked = { [weak self, model] row in
            if model.takeSnippet(row) { self?.show() }
        }
    }

    /// Before the composer writes the body into the text view.
    func update(_ composer: Composer) {
        if draft != composer.draft.id {
            draft = composer.draft.id
            applied = composer.insertion?.serial ?? 0
        }
        if let change = composer.insertion, change.serial != applied {
            // First, since typing the change in comes back here.
            applied = change.serial
            host.window?.makeFirstResponder(textView)
            if let text = change.text {
                let old = textView.string as NSString
                if change.range.upperBound <= old.length,
                   old.replacingCharacters(in: change.range, with: text) == composer.body {
                    textView.insertText(text, replacementRange: change.range)
                } else {
                    textView.string = composer.body
                }
            }
            select(change.selection)
        }
        // A picker took the caret; it goes back to the body.
        if model.overlay != nil {
            covered = true
        } else if covered {
            covered = false
            host.window?.makeFirstResponder(textView)
        }
    }

    func typed() {
        model.bodyTyped(textView.selectedRange())
        show()
    }

    func selectionChanged() {
        // Text put there by the app moves the caret too; only the reader's caret counts.
        guard host.window?.firstResponder === textView else { return }
        model.bodySelected(textView.selectedRange())
        show()
    }

    func ended() {
        model.closeSnippetList()
        show()
    }

    func command(_ selector: Selector) -> Bool {
        let handled: Bool
        switch selector {
        case #selector(NSResponder.moveDown(_:)): handled = model.moveSnippetList(1)
        case #selector(NSResponder.moveUp(_:)): handled = model.moveSnippetList(-1)
        case #selector(NSResponder.insertNewline(_:)): handled = model.takeSnippet()
        case #selector(NSResponder.insertTab(_:)): handled = model.takeSnippet() || blank(backwards: false)
        case #selector(NSResponder.insertBacktab(_:)): handled = blank(backwards: true)
        default: return false
        }
        if handled { show() }
        return handled
    }

    private func blank(backwards: Bool) -> Bool {
        guard let range = model.nextBlank(backwards: backwards) else { return false }
        select(range)
        return true
    }

    private func select(_ range: NSRange) {
        guard range.upperBound <= (textView.string as NSString).length else { return }
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
    }

    func show() {
        guard let open = model.composer?.snippetList else {
            list.isHidden = true
            return
        }
        list.show(open.rows.map { snippet in
            let preview = snippet.body.split(whereSeparator: \.isNewline).joined(separator: " ")
            return Address(name: ";" + snippet.trigger, email: String(preview.prefix(80)))
        }, selected: open.selected)
        list.isHidden = false
        host.addSubview(list)
        place()
    }

    /// Under the line being typed, or over it when there is no room.
    func place() {
        guard !list.isHidden, let window = host.window else { return }
        let caret = textView.firstRect(forCharacterRange: textView.selectedRange(), actualRange: nil)
        let line = host.convert(window.convertFromScreen(caret), from: nil)
        let size = NSSize(width: min(440, scroll.frame.width), height: list.fittingHeight)
        var y = line.maxY + 4
        if y + size.height > scroll.frame.maxY { y = max(0, line.minY - 4 - size.height) }
        let x = max(scroll.frame.minX, min(line.minX, scroll.frame.maxX - size.width))
        list.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}
