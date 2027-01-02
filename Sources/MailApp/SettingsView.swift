import AppKit
import MailUI

/// Settings, in place of the list and the thread. Sections are picked in the sidebar.
final class SettingsView: NSView, FormHost {
    private struct Signature: Equatable {
        var section: SettingsSection
        var language: Language
        var reading: ReadingMode
        var tabs: Bool
        var choices: [String]
    }

    let model: MailModel
    private let header = Canvas()
    private let scroller = Scroller()
    private var signature: Signature?
    private var scrolled: SettingsSection?
    /// Targets of pop-up buttons and fields, which hold them weakly.
    var actions: [ControlAction] = []
    var signatureEditor: SignatureEditor?
    var snippetEditor: SignatureEditor?
    var promptEditor: SignatureEditor?
    var skillEditor: SignatureEditor?
    var snippetName: NSView?
    var snippetFocus = (edits: 0, leaves: 0)
    private(set) var headerControls: [NSView] = []
    /// Set by the root view: without the sidebar column the header carries the sections.
    var showsTabs = false
    var leadingInset: CGFloat = 0

    override var isFlipped: Bool { true }

    init(model: MailModel) {
        self.model = model
        super.init(frame: .zero)
        addSubview(header)
        addSubview(scroller)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 56)
        scroller.frame = NSRect(x: 0, y: 56, width: bounds.width, height: max(0, bounds.height - 56))
        var x = bounds.width - 16
        for view in headerControls.reversed() {
            x -= view.frame.width
            view.frame.origin = NSPoint(x: x, y: 14)
            x -= 6
        }
    }

    static func title(_ section: SettingsSection, _ text: any Strings) -> String {
        switch section {
        case .general: text.general
        case .reading: text.reading
        case .shortcuts: text.shortcuts
        case .accounts: text.accountsTitle
        case .labels: text.labelsTitle
        case .writing: text.writing
        case .snippets: text.snippetsTitle
        case .ai: text.aiSection
        case .worker: text.workerTitle
        case .data: text.dataTitle
        case .tidy: text.tidyTitle
        }
    }

    func update() {
        guard let section = model.settings else {
            signature = nil
            return
        }
        let next = Signature(section: section, language: model.language, reading: model.reading, tabs: showsTabs, choices: choices(section))
        if next != signature {
            signature = next
            updateHeader(section)
            updateContent(section)
            needsLayout = true
        }
        if section == .snippets { focusSnippet() }
    }

    /// Everything picked on the page. Typed text is left out, so typing does not rebuild it.
    private func choices(_ section: SettingsSection) -> [String] {
        var all: [String] = ["\(model.hasKey)", "\(model.aiSpent)", "\(model.accounts.map(\.ai))",
                   "\(model.accounts.map(\.agent))", "\(model.agentServer)", "\(model.aiSettings)", "\(model.agentLog.map(\.date))",
                   "\(model.hasWorkerSecret)", "\(model.workerStatus)", "\(model.accounts.map(\.worker))",
                   "\(model.notifications)", "\(model.dockBadge)", "\(model.quoteReplies)", "\(model.remoteImages)", "\(model.senderIcons)", model.afterArchive.rawValue, model.swipeRight.rawValue, model.swipeLeft.rawValue,
                   "\(model.undoSeconds)", "\(model.signatureImports)", model.defaultSender ?? "", model.shownAccount?.id ?? ""]
        all += model.accounts.map { "\(model.photos[$0.id] ?? .off)" }
        all += model.accounts.map { "\($0.id)|\($0.needsLogin)|\($0.color ?? -1)|\($0.symbol ?? -1)" }
        if section == .tidy {
            all += ["\(model.tidyPage)", "\(model.tidyAge)", "\(String(describing: model.tidying))", "\(model.rules.count)"]
        }
        if section == .accounts { all.append(model.syncStatus ?? "") }
        if section == .snippets {
            all += model.snippets.map(\.id)
            all += [model.editedSnippet?.id ?? "", "\(model.snippetEdits)"]
        }
        if section == .labels { all += model.namedLabels.map { "\($0.name)|\($0.kind.rawValue)|\($0.accountIDs.count)" } }
        return all
    }

    private func updateHeader(_ section: SettingsSection) {
        let title = showsTabs ? "" : Self.title(section, model.text)
        let inset = leadingInset
        header.painter = { bounds in
            Theme.line.setFill()
            NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
            Draw.text(title, in: NSRect(x: inset + 20, y: 0, width: bounds.width - inset - 40, height: bounds.height),
                      font: Theme.font(15, .semibold), color: Theme.ink)
        }
        headerControls.forEach { $0.removeFromSuperview() }
        headerControls = []
        if showsTabs {
            // Ten sections do not fit side by side in a narrow window.
            let tabs = popUp(SettingsSection.allCases.map { Self.title($0, model.text) },
                             selected: SettingsSection.allCases.firstIndex(of: section) ?? 0,
                             label: model.text.settings) { [model] index in model.showSettings(SettingsSection.allCases[index]) }
            headerControls = [tabs, Buttons.make("Esc", kind: .quiet) { [model] in model.closeSettings() }]
        }
        headerControls.forEach(header.addSubview)
    }

    private func updateContent(_ section: SettingsSection) {
        let column = scroller.column, text = model.text
        column.removeAll()
        actions = []
        snippetName = nil
        column.maxContentWidth = 720
        column.insets = NSEdgeInsets(top: 24, left: 20, bottom: 40, right: 20)
        switch section {
        case .general:
            let notify = Segmented.make([text.on, text.off], selected: model.notifications ? 0 : 1) { [model] index in
                model.setNotifications(index == 0)
            }
            let badge = Segmented.make([text.on, text.off], selected: model.dockBadge ? 0 : 1) { [model] index in
                model.setDockBadge(index == 0)
            }
            column.add(group([row(text.languageLabel, control: languagePopUp()),
                              row(text.notificationsLabel, control: notify),
                              row(text.dockBadgeLabel, control: badge)]))
        case .reading:
            let modes = ReadingMode.allCases
            let picker = Segmented.make([ "Auto", "HTML", text.textMode ],
                                        selected: modes.firstIndex(of: model.reading) ?? 0) { [model] index in
                model.setReading(modes[index])
            }
            let images = Segmented.make([text.block, text.show], selected: model.remoteImages ? 1 : 0) { [model] index in
                model.remoteImages = index == 1
                model.savePreferences()
            }
            let icons = Segmented.make([text.on, text.off], selected: model.senderIcons ? 0 : 1) { [model] index in
                model.senderIcons = index == 0
                model.savePreferences()
            }
            let after = AfterArchive.allCases
            let next = Segmented.make([text.nextChoice, text.previousChoice, text.listChoice],
                                      selected: after.firstIndex(of: model.afterArchive) ?? 0) { [model] index in
                model.afterArchive = after[index]
                model.savePreferences()
            }
            column.add(group([row(text.openMailAsLabel, sub: text.autoHint, control: picker),
                              row(text.remoteImagesLabel, sub: text.imagesWarning, control: images),
                              row(text.senderIconsLabel, sub: text.senderIconsNote, control: icons)]))
            column.add(group([row(text.afterArchiveLabel, control: next)]), gap: 16)
            let actions = SwipeAction.allCases, names = actions.map(model.name)
            let right = popUp(names, selected: actions.firstIndex(of: model.swipeRight) ?? 0,
                              label: text.swipeRightLabel) { [model] index in
                model.swipeRight = actions[index]
                model.savePreferences()
            }
            let left = popUp(names, selected: actions.firstIndex(of: model.swipeLeft) ?? 0,
                             label: text.swipeLeftLabel) { [model] index in
                model.swipeLeft = actions[index]
                model.savePreferences()
            }
            column.add(group([row(text.swipeRightLabel, control: right), row(text.swipeLeftLabel, control: left)]), gap: 16)
        case .shortcuts:
            column.add(group(model.shortcutRows.map { row($0.title, key: $0.shortcut) }))
        case .accounts: accountsPage(column)
        case .labels: labelsPage(column)
        case .writing: writingPage(column)
        case .snippets: snippetsPage(column)
        case .worker: workerPage(column)
        case .data: dataPage(column)
        case .tidy: tidyPage(column)
        case .ai: aiPage(column)
        }
        scroller.relayout()
        if scrolled != section { scroller.scrollToTop() }
        scrolled = section
    }

    private func languagePopUp() -> NSView {
        popUp(Language.allCases.map(\.name), selected: Language.allCases.firstIndex(of: model.language) ?? 0,
              label: model.text.languageLabel) { [model] index in model.setLanguage(Language.allCases[index]) }
    }
}

/// Target of a control, as a closure.
@MainActor
final class ControlAction: NSObject {
    private let work: (NSControl) -> Void
    init(_ work: @escaping (NSControl) -> Void) { self.work = work }
    @objc func run(_ sender: NSControl) { work(sender) }
}
