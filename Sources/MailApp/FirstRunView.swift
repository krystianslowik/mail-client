import AppKit
import MailCore
import MailUI

/// Shown instead of the list and the thread until there is an account.
final class FirstRunView: NSView {
    private struct Signature: Equatable {
        var login: LoginState
        var kind: ProviderKind
        var language: Language
        var problem: String?
    }

    private let model: MailModel
    private let column = Column()
    private var signature: Signature?
    private(set) var controls: [NSView] = []

    override var isFlipped: Bool { true }

    init(model: MailModel) {
        self.model = model
        super.init(frame: .zero)
        addSubview(column)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let width = min(400, bounds.width - 48)
        let height = column.height(for: width)
        column.frame = NSRect(x: (bounds.width - width) / 2, y: max(24, (bounds.height - height) / 2),
                              width: width, height: height)
        column.needsLayout = true
    }

    func update() {
        let next = Signature(login: model.login, kind: model.loginKind, language: model.language, problem: model.problem)
        guard next != signature else { return }
        signature = next
        column.removeAll()
        controls = []
        let text = model.text
        let title: String, note: String
        var buttons: [Fixed] = []
        switch model.login {
        case .idle:
            title = text.addGmail
            note = text.loginInBrowser
            buttons = [Buttons.make(text.signInGoogle, key: "↩", kind: .main) { [model] in model.signIn(.gmail) },
                       Buttons.make(text.signInMicrosoft) { [model] in model.signIn(.microsoft) },
                       Buttons.make(text.imapOther, kind: .quiet) { [model] in model.addIMAP() }]
        case .waiting:
            title = text.waitingBrowser
            note = model.loginKind == .microsoft ? text.microsoftFinishInBrowser : text.finishInBrowser
            buttons = [Buttons.make(text.openAgain) { [model] in model.signIn() },
                       Buttons.make(text.cancel, key: "Esc", kind: .quiet) { [model] in model.cancelLogin() }]
        case .failed(let reason):
            title = text.loginFailed
            note = reason
            buttons = [Buttons.make(text.tryAgain, key: "↩", kind: .main) { [model] in model.signIn() },
                       Buttons.make(text.copyDetails, kind: .quiet) { [model] in model.onEffect(.copy(reason)) }]
        }
        column.add(Paragraph.make(title, size: 24, weight: .semibold))
        column.add(Paragraph.make(note, size: 13, color: Theme.ink2), gap: 12)
        if let problem = model.problem { column.add(Paragraph.make(problem, size: 13, weight: .semibold), gap: 12) }
        let row = Fixed.drawing(28) { _ in }
        var x: CGFloat = 0
        for button in buttons {
            button.frame.origin = NSPoint(x: x, y: 0)
            x += button.frame.width + 8
            row.addSubview(button)
        }
        controls = buttons
        column.add(row, gap: 20)
        needsLayout = true
    }
}
