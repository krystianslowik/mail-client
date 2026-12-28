import AppKit
import MailCore
import MailUI

/// A one-line field that reports every change and when editing ends.
final class LiveField: NSTextField, NSTextFieldDelegate {
    var changed: (String) -> Void = { _ in }
    var done: () -> Void = {}

    func controlTextDidChange(_ notification: Notification) { changed(stringValue) }
    func controlTextDidEndEditing(_ notification: Notification) { done() }
}

/// The signature box.
final class SignatureEditor: OverlayScrollView, NSTextViewDelegate, Sizing {
    let textView = NSTextView(frame: .zero)
    var changed: (String) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = Theme.font(13)
        textView.textColor = Theme.ink
        textView.insertionPointColor = Theme.ink
        textView.isVerticallyResizable = true
        textView.autoresizingMask = .width
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.delegate = self
        documentView = textView
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.borderColor = Theme.line.cgColor
    }

    override var wantsUpdateLayer: Bool { true }

    func height(for width: CGFloat) -> CGFloat { 120 }

    func textDidChange(_ notification: Notification) { changed(textView.string) }
}

extension SettingsView {
    func field(_ value: String, placeholder: String, label: String,
               changed: @escaping (String) -> Void, done: @escaping () -> Void) -> NSView {
        let field = LiveField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = value
        field.placeholderString = placeholder
        field.setAccessibilityLabel(label)
        field.changed = changed
        field.done = done
        field.delegate = field
        return field
    }

    /// Kept between rebuilds of the page, so the cursor stays put.
    func editor(_ account: Account) -> SignatureEditor {
        let editor = signatureEditor ?? SignatureEditor()
        signatureEditor = editor
        if editor.textView.string != account.signature { editor.textView.string = account.signature }
        editor.textView.setAccessibilityLabel(model.text.signatureLabel)
        editor.changed = { [model] value in model.update(account: account.id, quiet: true) { $0.signature = value } }
        return editor
    }
}
