import AppKit
import MailUI

/// Settings, in place of the list and the thread. Sections are picked in the sidebar.
final class SettingsView: NSView {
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
        case .data: text.dataTitle
        }
    }

    func update() {
        guard let section = model.settings else {
            signature = nil
            return
        }
        let next = Signature(section: section, language: model.language, reading: model.reading, tabs: showsTabs, choices: choices(section))
        guard next != signature else { return }
        signature = next
        updateHeader(section)
        updateContent(section)
        needsLayout = true
    }

    /// Everything picked on the page. Typed text is left out, so typing does not rebuild it.
    private func choices(_ section: SettingsSection) -> [String] {
        var all = ["\(model.notifications)", "\(model.quoteReplies)", "\(model.remoteImages)", model.afterArchive.rawValue,
                   "\(model.undoSeconds)", model.defaultSender ?? "", model.shownAccount?.id ?? ""]
        all += model.accounts.map { "\($0.id)|\($0.needsLogin)|\($0.color ?? -1)|\($0.symbol ?? -1)" }
        if section == .accounts { all.append(model.syncStatus ?? "") }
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
            // Seven sections do not fit side by side in a narrow window.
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
        column.maxContentWidth = 720
        column.insets = NSEdgeInsets(top: 24, left: 20, bottom: 40, right: 20)
        switch section {
        case .general:
            let notify = Segmented.make([text.on, text.off], selected: model.notifications ? 0 : 1) { [model] index in
                model.setNotifications(index == 0)
            }
            column.add(group([row(text.languageLabel, control: languagePopUp()),
                              row(text.notificationsLabel, control: notify)]))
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
            let after = AfterArchive.allCases
            let next = Segmented.make([text.nextChoice, text.previousChoice, text.listChoice],
                                      selected: after.firstIndex(of: model.afterArchive) ?? 0) { [model] index in
                model.afterArchive = after[index]
                model.savePreferences()
            }
            column.add(group([row(text.openMailAsLabel, sub: text.autoHint, control: picker),
                              row(text.remoteImagesLabel, sub: text.imagesWarning, control: images)]))
            column.add(group([row(text.afterArchiveLabel, control: next)]), gap: 16)
        case .shortcuts:
            let keys: [(String, String)] = [
                (text.nextThread, "J  ↓"), (text.previousThread, "K  ↑"), (text.openThread, "↩"), (text.back, "Esc"),
                (text.archive, "E"), (text.moveToFolder, "V"), (text.labels, "L"), (text.mark, "X"),
                (text.expandThread, "O"), (text.undo, "Z  ⌘Z"), (text.searchMail, "/"), (text.toggleSidebar, "["),
                (text.commands, "⌘K"), (text.refresh, "⌘R"), (text.settings, "⌘,"),
            ]
            column.add(group(keys.map { row($0.0, key: $0.1) }))
        case .accounts: accountsPage(column)
        case .labels: labelsPage(column)
        case .writing: writingPage(column)
        case .data: dataPage(column)
        }
        scroller.relayout()
        if scrolled != section { scroller.scrollToTop() }
        scrolled = section
    }

    /// Rows in one outlined box, with lines between them.
    func group(_ rows: [Fixed]) -> Fixed {
        let heights = rows.map(\.fixedHeight)
        let box = Fixed.drawing(heights.reduce(0, +)) { bounds in
            Draw.box(bounds, radius: 12, fill: Theme.line)
            Draw.box(bounds.insetBy(dx: 1, dy: 1), radius: 11, fill: Theme.page)
            var y: CGFloat = 0
            Theme.line.setFill()
            for height in heights.dropLast() {
                y += height
                NSRect(x: 0, y: y, width: bounds.width, height: 1).fill()
            }
        }
        box.onLayout = { bounds in
            var y: CGFloat = 0
            for row in rows {
                row.frame = NSRect(x: 0, y: y, width: bounds.width, height: row.fixedHeight)
                y += row.fixedHeight
            }
        }
        for row in rows {
            box.addSubview(row)
        }
        return box
    }

    func row(_ label: String, sub: String = "", key: String = "", control: NSView? = nil) -> Fixed {
        let height: CGFloat = control == nil ? 40 : sub.isEmpty ? 48 : 60
        let row = Fixed.drawing(height) { bounds in
            let room = bounds.width - 24
            if sub.isEmpty {
                Draw.text(label, in: NSRect(x: 12, y: 0, width: room, height: bounds.height), font: Theme.font(13), color: Theme.ink)
            } else {
                Draw.text(label, in: NSRect(x: 12, y: 12, width: room, height: 17), font: Theme.font(13), color: Theme.ink)
                Draw.text(sub, in: NSRect(x: 12, y: 32, width: room, height: 16), font: Theme.font(12), color: Theme.ink2)
            }
            Draw.text(key, in: NSRect(x: 12, y: 0, width: room, height: bounds.height),
                      font: Theme.font(12, .medium), color: Theme.ink2, align: .right)
        }
        if let control {
            row.onLayout = { bounds in
                control.frame.origin = NSPoint(x: bounds.width - control.frame.width - 12,
                                               y: ((bounds.height - control.frame.height) / 2).rounded())
            }
            row.addSubview(control)
        }
        return row
    }

    private func languagePopUp() -> NSView {
        popUp(Language.allCases.map(\.name), selected: Language.allCases.firstIndex(of: model.language) ?? 0,
              label: model.text.languageLabel) { [model] index in model.setLanguage(Language.allCases[index]) }
    }

    func popUp(_ titles: [String], selected: Int, label: String, choose: @escaping (Int) -> Void) -> NSPopUpButton {
        let button = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 28), pullsDown: false)
        // Menu items by hand: `addItems` would merge two accounts with the same name.
        for title in titles { button.menu?.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: "")) }
        button.selectItem(at: selected)
        let action = ControlAction { control in
            if let popUp = control as? NSPopUpButton, popUp.indexOfSelectedItem >= 0 { choose(popUp.indexOfSelectedItem) }
        }
        button.target = action
        button.action = #selector(ControlAction.run)
        button.setAccessibilityLabel(label)
        actions.append(action)
        return button
    }
}

/// Target of a control, as a closure.
@MainActor
final class ControlAction: NSObject {
    private let work: (NSControl) -> Void
    init(_ work: @escaping (NSControl) -> Void) { self.work = work }
    @objc func run(_ sender: NSControl) { work(sender) }
}
