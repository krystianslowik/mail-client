import AppKit
import MailCore
import MailUI

/// The message being written. One instance sits under the thread for a reply, one in a window of
/// its own for a new message. The text fields live as long as the view, so a sync never takes the
/// focus away.
final class ComposerView: NSView, NSTextFieldDelegate, NSTextViewDelegate {
    private struct Signature: Equatable {
        var id: String
        var account: String
        var sender: String
        var accounts: [String]
        var files: [Draft.File]
        var awaiting: Bool
        var problem: String?
        var writes: Bool
        var reminder: String
        var quoted: Bool
        var language: Language
    }

    private let model: MailModel
    private let inline: Bool
    private let toField = RecipientField()
    private let ccField = RecipientField()
    private let bccField = RecipientField()
    private let subjectField = NSTextField()
    private let suggestions = SuggestionList()
    private let textScroll = OverlayScrollView(frame: .zero)
    private let textView = ComposerTextView(frame: .zero)
    private lazy var snippets = ComposerSnippets(model: model, host: self, textView: textView, scroll: textScroll)
    private var chrome: [NSView] = []
    private var signature: Signature?
    private var shown: String?
    private(set) var controls: [NSView] = []
    /// Where the labelled rows start, and the rows themselves with their labels.
    private var rows: [(label: String, y: CGFloat)] = []
    private var separators: [CGFloat] = []

    override var isFlipped: Bool { true }

    private static let side: CGFloat = 24
    private static let rowHeight: CGFloat = 40

    init(model: MailModel, inline: Bool) {
        self.model = model
        self.inline = inline
        super.init(frame: .zero)
        subjectField.isBordered = false
        subjectField.drawsBackground = false
        subjectField.focusRingType = .none
        subjectField.font = Theme.font(13)
        subjectField.textColor = Theme.ink
        subjectField.usesSingleLineMode = true
        subjectField.cell?.isScrollable = true
        subjectField.delegate = self
        for (field, which) in [(toField, Composer.Field.to), (ccField, .cc), (bccField, .bcc)] {
            // A field that loses the keyboard to another message says its value once more: not into that one.
            field.changed = { [weak self, model] value in
                guard let self, self.shown == model.composer?.draft.id else { return }
                model.edit(which, value)
            }
            field.resized = { [weak self] in self?.needsLayout = true }
            field.completing = { [weak self, model] query, taken in
                model.complete(which, query, taken: taken)
                self?.showSuggestions()
            }
            field.moveCompletion = { [weak self, model] step in
                guard model.moveCompletion(step) else { return false }
                self?.showSuggestions()
                return true
            }
            field.takeCompletion = { [weak self, model] in
                let address = model.takeCompletion()
                if address != nil { self?.showSuggestions() }
                return address
            }
            field.endCompletion = { [weak self, model] in
                model.closeCompletion()
                self?.showSuggestions()
            }
            addSubview(field)
        }
        addSubview(subjectField)
        toField.input.nextKeyView = ccField.input
        ccField.input.nextKeyView = bccField.input
        bccField.input.nextKeyView = subjectField
        subjectField.nextKeyView = textView
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = Theme.font(15)
        textView.textColor = Theme.ink
        textView.insertionPointColor = Theme.ink
        textView.isVerticallyResizable = true
        textView.autoresizingMask = .width
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.delegate = self
        textView.model = model
        registerForDraggedTypes(Attachables.types)
        textScroll.documentView = textView
        addSubview(textScroll)
        suggestions.isHidden = true
        suggestions.picked = { [weak self, model] row in
            guard let which = model.composer?.completion?.field, let address = model.takeCompletion(row),
                  let self else { return }
            field(which).take(address)
            showSuggestions()
        }
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func controlTextDidChange(_ notification: Notification) {
        model.edit(.subject, subjectField.stringValue)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        Attachables.accepts(sender) ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        Attachables.accepts(sender) ? .copy : []
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard Attachables.accepts(sender) else { return false }
        Attachables.add(sender.draggingPasteboard, to: model)
        return true
    }

    func textDidChange(_ notification: Notification) {
        model.edit(.body, textView.string)
        snippets.typed()
    }

    func textDidEndEditing(_ notification: Notification) {
        snippets.ended()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        snippets.selectionChanged()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        snippets.command(commandSelector)
    }

    func update() {
        guard let composer = model.composer, composer.inline == inline else {
            isHidden = true
            shown = nil
            signature = nil
            return
        }
        isHidden = false
        let new = shown != composer.draft.id
        shown = composer.draft.id
        // Typed text already matches the model, so only changes made elsewhere are written back.
        for (field, value) in [(toField, composer.to), (ccField, composer.cc), (bccField, composer.bcc)] {
            field.removeLabel = model.text.removeFile
            field.show(value)
        }
        if subjectField.stringValue != composer.subject { subjectField.stringValue = composer.subject }
        snippets.update(composer)
        if textView.string != composer.body { textView.string = composer.body }
        if new { textView.undoManager?.removeAllActions() }
        let next = Signature(id: composer.draft.id, account: composer.draft.accountID, sender: composer.draft.sender,
                             accounts: model.accounts.map(\.id), files: composer.draft.files,
                             awaiting: composer.draft.awaiting != nil,
                             problem: composer.problem, writes: model.canDraft, reminder: model.followUpButton, quoted: !composer.draft.quote.isEmpty, language: model.language)
        if next != signature {
            signature = next
            rebuild(composer)
        }
        showSuggestions()
        snippets.show()
        needsLayout = true
        needsDisplay = true
        if new {
            window?.makeFirstResponder(composer.to.isEmpty ? toField.input : textView)
            snippets.selectionChanged()
        }
    }

    private func field(_ which: Composer.Field) -> RecipientField {
        which == .cc ? ccField : which == .bcc ? bccField : toField
    }

    private func showSuggestions() {
        guard let list = model.composer?.completion, model.composer?.inline == inline, !list.rows.isEmpty else {
            suggestions.isHidden = true
            return
        }
        suggestions.show(list.rows, selected: list.selected)
        suggestions.isHidden = false
        // Over everything, the buttons rebuilt since included.
        addSubview(suggestions)
        needsLayout = true
    }

    private func placeSuggestions() {
        guard !suggestions.isHidden, let which = model.composer?.completion?.field else { return }
        let field = field(which)
        let size = NSSize(width: min(440, field.frame.width), height: suggestions.fittingHeight)
        var y = field.frame.minY + field.input.frame.maxY + 6
        // Above the input when there is no room below: a click outside the view would miss.
        if y + size.height > bounds.height {
            y = max(0, field.frame.minY + field.input.frame.minY - 6 - size.height)
        }
        suggestions.frame = NSRect(origin: NSPoint(x: field.frame.minX, y: y), size: size)
    }

    private func rebuild(_ composer: Composer) {
        chrome.forEach { $0.removeFromSuperview() }
        chrome = []
        controls = []
        let text = model.text
        for (field, label) in [(toField.input, text.toLabel), (ccField.input, text.ccLabel), (bccField.input, text.bccLabel),
                               (subjectField, text.subjectLabel)] {
            field.setAccessibilityLabel(label)
        }
        textView.setAccessibilityLabel(text.newMessage)

        // A reply stays in its thread's account; a new message can leave from any.
        let senders = model.senderChoices
        if !senders.isEmpty {
            let chosen = senders.firstIndex { $0.accountID == composer.draft.accountID && $0.address == composer.draft.sender }
            let titles = senders.map(\.title), width = titles.reduce(0) { $0 + Draw.width($1, Theme.font(13, .semibold)) + 26 }
            // Side by side while they are few; else the one chosen, and a list to search.
            let room = bounds.width > 0 ? bounds.width - 2 * Self.side - 64 : 420
            let picker = senders.count <= MailModel.accountsInRow && width < min(420, room)
                ? Segmented.make(titles, selected: chosen ?? 0) { [model] index in
                    model.setSender(senders[index].accountID, address: senders[index].address)
                } : Buttons.choice(model.senderTitle, label: text.pickSender, room: room) { [model] in model.pickSender() }
            add(picker, name: "from")
        }
        for file in composer.draft.files { add(chip(file), name: "file") }
        if composer.draft.awaiting != nil {
            // A click gives up on them, so the rest can be sent.
            let title = text.awaitedFiles
            let width = Draw.width(title, Theme.font(12))
            let waiting = Canvas(label: title, action: { [model] in model.dropAwaitedFiles() }) { bounds in
                Draw.box(bounds, radius: 7, fill: Theme.f0)
                Draw.text(title, in: NSRect(x: 9, y: 0, width: width, height: bounds.height), font: Theme.font(12), color: Theme.ink2)
                Draw.symbol("xmark", in: NSRect(x: bounds.width - 20, y: 0, width: 12, height: bounds.height), size: 9, color: Theme.ink2)
            }
            waiting.frame.size = NSSize(width: width + 32, height: 24)
            add(waiting, name: "file")
        }
        if !composer.draft.quote.isEmpty {
            let note = text.quoteIncluded
            add(Canvas.drawing { bounds in
                Draw.text(note, in: bounds, font: Theme.font(12), color: Theme.ink2)
            }, name: "quote")
        }
        if let problem = composer.problem {
            add(Canvas.drawing { bounds in
                Draw.text(problem, in: bounds, font: Theme.font(12, .semibold), color: Theme.ink)
            }, name: "problem")
        }
        let attach = Buttons.icon("paperclip", label: text.attach) { [weak self] in self?.pickFiles() }
        let discard = Buttons.icon("trash", label: text.discard) { [model] in model.discardDraft() }
        let close = Buttons.make(text.close, key: "Esc", kind: .quiet) { [model] in model.closeComposer() }
        let send = Buttons.make(text.send, key: "⌘↩", kind: .main) { [model] in model.send() }
        let later = Buttons.make(text.sendLater, kind: .quiet) { [model] in model.showSendLater() }
        if model.canDraft {
            let write = Buttons.make(text.writeWithAI, kind: .quiet) { [model] in model.showDraftWish() }
            add(write, name: "ai")
            controls.append(write)
        }
        // An icon until a wait is chosen: the bar is short of room.
        let remind: NSView = composer.draft.followUp == nil
            ? Buttons.icon("bell", label: model.followUpButton) { [model] in model.showFollowUp() }
            : Buttons.make(model.followUpButton, kind: .quiet) { [model] in model.showFollowUp() }
        let bar: [(NSView, String)] = [(attach, "attach"), (later, "later"), (remind, "remind"), (discard, "discard"),
                                       (close, "close"), (send, "send")]
        for (view, name) in bar {
            add(view, name: name)
            controls.append(view)
        }
    }

    private var named: [(name: String, view: NSView)] { chrome.map { ($0.identifier?.rawValue ?? "", $0) } }

    private func add(_ view: NSView, name: String) {
        view.identifier = NSUserInterfaceItemIdentifier(name)
        addSubview(view)
        chrome.append(view)
    }

    private func chip(_ file: Draft.File) -> Canvas {
        let size = ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file)
        let title = "\(file.filename) · \(size)"
        let width = min(Draw.width(title, Theme.font(12)), 240)
        let chip = Canvas(label: "\(model.text.removeFile): \(file.filename)", action: { [model] in model.detach(file.id) }) { bounds in
            Draw.box(bounds, radius: 7, fill: Theme.f1)
            Draw.text(title, in: NSRect(x: 9, y: 0, width: width, height: bounds.height), font: Theme.font(12), color: Theme.ink)
            Draw.symbol("xmark", in: NSRect(x: bounds.width - 20, y: 0, width: 12, height: bounds.height), size: 9, color: Theme.ink2)
        }
        chip.frame.size = NSSize(width: width + 32, height: 24)
        return chip
    }

    override func layout() {
        super.layout()
        guard let composer = model.composer, composer.inline == inline else { return }
        let side = Self.side
        let width = max(0, bounds.width - 2 * side)
        let text = model.text
        rows = []
        separators = []
        var y: CGFloat = inline ? 12 : 60
        func row(_ label: String, _ view: NSView) {
            rows.append((label, y))
            var height = Self.rowHeight
            if let recipients = view as? RecipientField {
                height = recipients.height(for: width - 64)
                view.frame = NSRect(x: side + 64, y: y, width: width - 64, height: height)
            } else if view is NSTextField {
                view.frame = NSRect(x: side + 64, y: y + (height - 18) / 2, width: width - 64, height: 18)
            } else {
                view.frame.origin = NSPoint(x: side + 64, y: y + (height - view.frame.height) / 2)
            }
            y += height
            separators.append(y - 1)
        }
        let picker = named.first { $0.name == "from" }?.view
        if let picker { row(text.fromLabel, picker) }
        let showCopies = !inline || !composer.cc.isEmpty
        row(text.toLabel, toField)
        if showCopies { row(text.ccLabel, ccField) }
        if !inline {
            row(text.bccLabel, bccField)
            row(text.subjectLabel, subjectField)
        }
        ccField.isHidden = !showCopies
        bccField.isHidden = inline
        subjectField.isHidden = inline

        var bottom = bounds.height - 48
        let buttons = Dictionary(named.map { ($0.name, $0.view) }, uniquingKeysWith: { a, _ in a })
        var x = side - 8
        for name in ["attach", "ai", "later", "remind", "discard"] {
            guard let button = buttons[name] else { continue }
            button.frame.origin = NSPoint(x: x, y: bottom)
            x += button.frame.width + 6
        }
        var right = bounds.width - side
        for name in ["send", "close"] {
            guard let button = buttons[name] else { continue }
            right -= button.frame.width
            button.frame.origin = NSPoint(x: right, y: bottom)
            right -= 6
        }
        for name in ["problem", "quote"] {
            guard let view = buttons[name] else { continue }
            bottom -= 22
            view.frame = NSRect(x: side, y: bottom, width: width, height: 18)
        }
        let files = named.filter { $0.name == "file" }.map(\.view)
        if !files.isEmpty {
            var fileX = side, lines: CGFloat = 1
            for file in files {
                if fileX + file.frame.width > side + width && fileX > side {
                    fileX = side
                    lines += 1
                }
                file.frame.origin = NSPoint(x: fileX, y: (lines - 1) * 32)
                fileX += file.frame.width + 6
            }
            bottom -= lines * 32 + 6
            for file in files { file.frame.origin.y += bottom }
        }
        textScroll.frame = NSRect(x: side, y: y + 10, width: width, height: max(40, bottom - y - 18))
        textView.frame.size.width = textScroll.contentSize.width
        textView.minSize = NSSize(width: 0, height: textScroll.contentSize.height)
        toField.layoutSubtreeIfNeeded()
        ccField.layoutSubtreeIfNeeded()
        bccField.layoutSubtreeIfNeeded()
        placeSuggestions()
        snippets.place()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if inline {
            Theme.line.setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        } else {
            Draw.text(model.text.newMessage, in: NSRect(x: Self.side, y: 20, width: bounds.width - 2 * Self.side, height: 24),
                      font: Theme.font(15, .semibold), color: Theme.ink)
        }
        for row in rows {
            Draw.text(row.label, in: NSRect(x: Self.side, y: row.y, width: 60, height: Self.rowHeight),
                      font: Theme.font(12), color: Theme.ink2)
        }
        Theme.line.setFill()
        for y in separators {
            NSRect(x: Self.side, y: y, width: bounds.width - 2 * Self.side, height: 1).fill()
        }
    }

    private func pickFiles() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            Attachables.add(panel.urls, to: model)
        }
    }
}
