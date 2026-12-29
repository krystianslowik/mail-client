import AppKit
import MailCore
import MailUI

/// The IMAP sign-in sheet: plain system controls over `IMAPForm`.
final class IMAPFormView: NSView, NSTextFieldDelegate {
    private(set) var form: IMAPForm
    private let text: any Strings
    var submit: () -> Void = {}
    var cancel: () -> Void = {}

    private let email = NSTextField(), password = NSSecureTextField(), user = NSTextField()
    private let imapHost = NSTextField(), imapPort = NSTextField(), imapSecurity = NSPopUpButton()
    private let smtpHost = NSTextField(), smtpPort = NSTextField(), smtpSecurity = NSPopUpButton()
    private let smtpPassword = NSSecureTextField()
    private let message = NSTextField(wrappingLabelWithString: "")
    private let folders = NSStackView()
    private var shownFolders: IMAPSetup.Found?
    private var main = NSButton()
    private var stack = NSStackView()

    private static let width: CGFloat = 460

    init(form: IMAPForm, text: any Strings) {
        self.form = form
        self.text = text
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 100))
        build()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var fittingSize: NSSize {
        NSSize(width: Self.width, height: stack.fittingSize.height + 40)
    }

    func focus() {
        window?.makeFirstResponder(form.email.isEmpty ? email : password)
    }

    private func label(_ string: String) -> NSTextField {
        let label = NSTextField(labelWithString: string)
        label.alignment = .right
        return label
    }

    private func build() {
        let title = NSTextField(labelWithString: text.imapTitle)
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        let note = NSTextField(wrappingLabelWithString: text.imapNote + " " + text.imapLabelsLocal)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = Self.width - 40
        message.preferredMaxLayoutWidth = Self.width - 40

        let fields: [(NSTextField, String, String)] = [
            (email, form.email, text.imapEmail), (password, form.password, text.imapPassword),
            (user, form.user, text.imapUser), (imapHost, form.imapHost, text.imapIncoming),
            (imapPort, form.imapPort, text.imapPort), (smtpHost, form.smtpHost, text.imapOutgoing),
            (smtpPort, form.smtpPort, text.imapPort), (smtpPassword, form.smtpPassword, text.imapSMTPPassword),
        ]
        for (field, value, name) in fields {
            field.stringValue = value
            field.delegate = self
            field.setAccessibilityLabel(name)
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: field === imapPort || field === smtpPort ? 70 : 280).isActive = true
        }
        user.placeholderString = text.imapEmail
        smtpPassword.placeholderString = text.imapIfDifferent
        for (popUp, security) in [(imapSecurity, form.imapSecurity), (smtpSecurity, form.smtpSecurity)] {
            popUp.addItems(withTitles: IMAPForm.Security.allCases.map(\.rawValue))
            popUp.selectItem(withTitle: security.rawValue)
            popUp.setAccessibilityLabel(text.imapSecurity)
            popUp.target = self
            popUp.action = #selector(chosen)
        }

        func line(_ port: NSTextField, _ security: NSPopUpButton) -> NSStackView {
            let row = NSStackView(views: [port, security])
            row.spacing = 8
            return row
        }
        let grid = NSGridView(views: [
            [label(text.imapEmail), email],
            [label(text.imapPassword), password],
            [label(text.imapIncoming), imapHost],
            [label(text.imapPort), line(imapPort, imapSecurity)],
            [label(text.imapOutgoing), smtpHost],
            [label(text.imapPort), line(smtpPort, smtpSecurity)],
            [label(text.imapUser), user],
            [label(text.imapSMTPPassword), smtpPassword],
        ])
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing

        folders.orientation = .vertical
        folders.alignment = .leading
        folders.spacing = 6

        main = NSButton(title: text.signIn, target: self, action: #selector(confirm))
        main.keyEquivalent = "\r"
        let close = NSButton(title: text.cancel, target: self, action: #selector(dismiss))
        close.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [close, main])
        buttons.spacing = 8

        stack = NSStackView(views: [title, note, grid, folders, message, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
        ])
    }

    func update(_ change: (inout IMAPForm) -> Void) {
        change(&form)
        refresh()
    }

    /// Brings what depends on the form up to date, without touching what is being typed.
    private func refresh() {
        for (field, value) in [(imapHost, form.imapHost), (smtpHost, form.smtpHost),
                               (imapPort, form.imapPort), (smtpPort, form.smtpPort)] where field.stringValue != value {
            field.stringValue = value
        }
        if shownFolders != form.found { showFolders() }
        let warning = form.isMicrosoft ? text.imapMicrosoft : form.busy ? text.imapChecking : form.error ?? ""
        message.stringValue = warning
        message.textColor = form.busy && !form.isMicrosoft ? .secondaryLabelColor : .labelColor
        message.isHidden = warning.isEmpty
        main.title = form.found == nil ? text.signIn : text.imapAdd
        main.isEnabled = form.setup != nil && !form.busy
        layoutSubtreeIfNeeded()
        window?.setContentSize(fittingSize)
    }

    private func showFolders() {
        shownFolders = form.found
        folders.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let found = form.found else { return }
        let note = NSTextField(wrappingLabelWithString: text.imapFoldersNote)
        note.preferredMaxLayoutWidth = Self.width - 40
        folders.addArrangedSubview(note)
        let rows: [[NSView]] = found.open.map { role -> [NSView] in
            let popUp = NSPopUpButton()
            // Sent and trash cannot be left out: without a folder one is made.
            let empty = role == .sent || role == .trash ? text.imapNewFolder : text.imapNoFolder
            popUp.menu?.addItem(NSMenuItem(title: empty, action: nil, keyEquivalent: ""))
            for folder in found.folders where folder.id != "INBOX" {
                let item = NSMenuItem(title: folder.name, action: nil, keyEquivalent: "")
                item.representedObject = folder.id
                popUp.menu?.addItem(item)
            }
            popUp.select(popUp.menu?.items.first { $0.representedObject as? String == form.roles[role] })
            if popUp.selectedItem == nil { popUp.selectItem(at: 0) }
            popUp.identifier = NSUserInterfaceItemIdentifier(role.rawValue)
            popUp.target = self
            popUp.action = #selector(roleChosen(_:))
            popUp.setAccessibilityLabel(name(role))
            return [label(name(role)), popUp]
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 6
        folders.addArrangedSubview(grid)
    }

    private func name(_ role: MailboxRole) -> String {
        switch role {
        case .sent: text.sent
        case .drafts: text.drafts
        case .trash: text.imapTrash
        case .archive: text.archive
        case .spam: text.imapSpam
        case .inbox, .other: ""
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        let value = field.stringValue
        update { form in
            if field === email { form.email = value }
            else if field === password { form.password = value }
            else if field === user { form.user = value }
            else if field === imapHost { form.imapHost = value }
            else if field === imapPort { form.imapPort = value }
            else if field === smtpHost { form.smtpHost = value }
            else if field === smtpPort { form.smtpPort = value }
            else if field === smtpPassword { form.smtpPassword = value }
            form.edited()
        }
    }

    @objc private func chosen() {
        update { form in
            form.imapSecurity = IMAPForm.Security(rawValue: imapSecurity.titleOfSelectedItem ?? "") ?? .tls
            form.smtpSecurity = IMAPForm.Security(rawValue: smtpSecurity.titleOfSelectedItem ?? "") ?? .tls
            form.edited()
        }
    }

    @objc private func roleChosen(_ popUp: NSPopUpButton) {
        guard let role = popUp.identifier.flatMap({ MailboxRole(rawValue: $0.rawValue) }) else { return }
        let folder = popUp.selectedItem?.representedObject as? String
        update { $0.roles[role] = folder }
    }

    @objc private func confirm() { submit() }
    @objc private func dismiss() { cancel() }
}
