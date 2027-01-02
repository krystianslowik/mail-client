import AppKit
import MailCore
import MailUI

/// Window content: sidebar, then a card with the list and the thread. In a narrow window the
/// sidebar is a drawer over the card.
final class RootView: NSView {
    private let model: MailModel
    let sidebar: SidebarView
    private let card = Canvas()
    let list: ThreadListView
    let pane: ThreadPaneView
    let settings: SettingsView
    let editor: EditorView
    let firstRun: FirstRunView
    private let separator = Canvas.drawing { bounds in
        Theme.line.setFill()
        bounds.fill()
    }
    let overlay: OverlayView
    let newMessage: ComposerView
    private let contextMenu: ContextMenuView
    private let newMessageScrim = Canvas.drawing { bounds in
        Theme.scrim.setFill()
        bounds.fill(using: .sourceOver)
    }
    private let newMessagePanel = Canvas.drawing { bounds in
        Draw.box(bounds, radius: 16, fill: Theme.page)
    }
    let habit: HabitCard
    private let panelHandle = PaneHandle()
    private let listHandle = PaneHandle()
    private let toast = Canvas()
    private var toastButton: NSView?
    private var toastShown: Toast?
    private let scrim = Canvas.drawing { bounds in
        Theme.scrim.setFill()
        bounds.fill(using: .sourceOver)
    }
    private let drawer = Canvas()
    var onLayout: () -> Void = {}
    /// The window is going away; nothing is worth animating.
    var still = false
    private lazy var driver = SpringDriver(view: self)
    private lazy var drag = ThreadDrag(model: model, root: self)
    // What was on screen, to move only what changes.
    private var drawerShown = false
    private var wasNarrow = false
    private var composerShown = false
    private var seenSends = 0

    override var isFlipped: Bool { true }

    init(model: MailModel) {
        self.model = model
        sidebar = SidebarView(model: model)
        list = ThreadListView(model: model)
        pane = ThreadPaneView(model: model)
        settings = SettingsView(model: model)
        editor = EditorView(model: model)
        firstRun = FirstRunView(model: model)
        overlay = OverlayView(model: model)
        habit = HabitCard(model: model)
        newMessage = ComposerView(model: model, inline: false)
        contextMenu = ContextMenuView(model: model)
        super.init(frame: .zero)
        // Copies and transforms need layers from the start.
        wantsLayer = true
        list.onDrag = { [weak self] key, row, point in self?.drag.run(key, row: row, from: point) ?? false }
        card.painter = { bounds in
            Draw.box(bounds, radius: 10, fill: Theme.line)
            Draw.box(bounds.insetBy(dx: 1, dy: 1), radius: 9, fill: Theme.page)
        }
        for view in [card, scrim, drawer, sidebar] as [NSView] { addSubview(view) }
        scrim.action = { [model] in model.toggleSidebar() }
        for view in [list, separator, pane, settings, editor, firstRun] { card.addSubview(view) }
        addSubview(panelHandle)
        addSubview(listHandle)
        wire(panelHandle, \.panel) { $0.panelWidth }
        wire(listHandle, \.list) { $0.listWidth }
        habit.isHidden = true
        addSubview(habit)
        // Hidden until there is something to say: an empty view would still take clicks.
        toast.isHidden = true
        addSubview(toast)
        newMessageScrim.action = { [model] in model.closeComposer() }
        newMessagePanel.action = {} // clicks inside do not close it
        newMessagePanel.addSubview(newMessage)
        addSubview(newMessageScrim)
        addSubview(newMessagePanel)
        addSubview(overlay)
        addSubview(contextMenu)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var columns: WindowLayout {
        WindowLayout(width: bounds.width, sidebarVisible: model.sidebarVisible, panes: model.panes)
    }

    /// The column follows the pointer; a double click goes back to the design's width.
    private func wire(_ handle: PaneHandle, _ width: WritableKeyPath<PaneWidths, Double?>,
                      _ shown: @escaping (WindowLayout) -> Double) {
        var start = 0.0
        handle.onStart = { [weak self] in start = self.map { shown($0.columns) } ?? 0 }
        handle.onDrag = { [weak self] delta in
            guard let self else { return }
            var next = model.panes
            next[keyPath: width] = start + Double(delta)
            // Kept as shown, so a drag past the limit has no dead travel on the way back.
            next[keyPath: width] = shown(WindowLayout(width: bounds.width, sidebarVisible: model.sidebarVisible, panes: next))
            model.resize(next)
        }
        handle.onEnd = { [weak self] in
            guard let self else { return }
            model.keepPanes()
            relayout(pane)
        }
        handle.onReset = { [weak self] in
            guard let self else { return }
            var next = model.panes
            next[keyPath: width] = nil
            model.resize(next)
            model.keepPanes()
        }
    }

    private func relayout(_ view: NSView) {
        view.needsLayout = true
        view.subviews.forEach(relayout)
    }

    /// An icon arrived: what is drawn changes, the views do not.
    func repaintAvatars() {
        func repaint(_ view: NSView) {
            view.needsDisplay = true
            view.subviews.forEach(repaint)
        }
        repaint(list)
        repaint(pane)
    }

    private var background: (from: NSColor, to: NSColor) {
        Theme.background(model.scope.map(model.tint))
    }

    /// Top left to bottom right, mostly downwards.
    private func fill(_ rect: NSRect) {
        NSGradient(starting: background.from, ending: background.to)?.draw(in: rect, angle: 55)
    }

    override func draw(_ dirtyRect: NSRect) { fill(bounds) }

    func update() {
        layoutColumns()
        sidebar.update()
        list.update()
        pane.update()
        settings.update()
        editor.update()
        firstRun.update()
        newMessage.update()
        overlay.update()
        contextMenu.frame = bounds
        contextMenu.update()
        updateToast()
        updateHabit()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        layoutColumns()
        list.update()
        pane.update()
        settings.update()
        editor.update()
        overlay.frame = bounds
        contextMenu.frame = bounds
        updateHabit()
        onLayout()
    }

    private func layoutColumns() {
        model.setNarrow(columns.narrow)
        let layout = columns
        let inset = CGFloat(WindowLayout.inset)
        let open = layout.narrow && model.drawerOpen
        let sidebarWidth = inset + CGFloat(layout.sidebarWidth)
        sidebar.panelWidth = CGFloat(layout.panelWidth)
        // A resize that changes the shape of the window is not a drawer being opened.
        let slides = open != drawerShown && layout.narrow == wasNarrow
        drawerShown = open
        wasNarrow = layout.narrow
        if slides && !open {
            for view in [drawer, sidebar] as [NSView] {
                dismiss(view, by: CGVector(dx: -(sidebarWidth + 24), dy: 0), style: style(.drawer))
            }
        }
        sidebar.isHidden = !(layout.column || open)
        sidebar.frame = NSRect(x: 0, y: 0, width: sidebarWidth, height: bounds.height)
        scrim.isHidden = !open
        scrim.frame = bounds
        drawer.isHidden = !open
        // Wider than the sidebar, to leave room for the shadow.
        drawer.frame = NSRect(x: 0, y: 0, width: sidebarWidth + 24, height: bounds.height)
        drawer.painter = { [weak self] bounds in
            let shape = NSBezierPath(roundedRect: NSRect(x: -16, y: 0, width: sidebarWidth + 16, height: bounds.height),
                                     xRadius: 16, yRadius: 16)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
            shadow.shadowBlurRadius = 18
            shadow.set()
            NSColor.black.setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()
            shape.addClip()
            self?.fill(NSRect(x: 0, y: 0, width: sidebarWidth, height: bounds.height))
        }
        card.frame = NSRect(x: CGFloat(layout.cardX), y: inset, width: CGFloat(layout.cardWidth),
                            height: max(0, bounds.height - 2 * inset))
        let width = card.frame.width, height = card.frame.height
        let listWidth = CGFloat(layout.listWidth)
        pane.compact = layout.compact
        pane.narrow = (layout.compact ? width : width - listWidth) < 560
        // Without the column the window buttons sit above the card's first column.
        list.leadingInset = layout.column ? 0 : 66
        list.showsSidebarButton = !layout.column
        pane.leadingInset = layout.compact && !layout.column ? 66 : 0
        if layout.compact {
            list.isHidden = model.threadInFront
            pane.isHidden = !model.threadInFront
            separator.isHidden = true
            list.frame = NSRect(x: 0, y: 0, width: width, height: height)
            pane.frame = list.frame
        } else {
            list.isHidden = false
            pane.isHidden = false
            separator.isHidden = false
            list.frame = NSRect(x: 0, y: 0, width: listWidth, height: height)
            separator.frame = NSRect(x: listWidth, y: 1, width: 1, height: height - 2)
            pane.frame = NSRect(x: listWidth + 1, y: 0, width: width - listWidth - 1, height: height)
        }
        settings.isHidden = model.settings == nil
        if model.settings != nil {
            list.isHidden = true
            pane.isHidden = true
            separator.isHidden = true
            settings.showsTabs = !layout.column
            settings.leadingInset = layout.column ? 0 : 66
            settings.frame = NSRect(x: 0, y: 0, width: width, height: height)
        }
        editor.isHidden = model.editor == nil
        if model.editor != nil {
            list.isHidden = true
            pane.isHidden = true
            separator.isHidden = true
            editor.compact = layout.compact
            editor.listWidth = listWidth
            editor.leadingInset = layout.column ? 0 : 66
            editor.frame = NSRect(x: 0, y: 0, width: width, height: height)
            editor.needsLayout = true
        }
        firstRun.isHidden = !model.firstRun
        if model.firstRun {
            list.isHidden = true
            pane.isHidden = true
            separator.isHidden = true
            firstRun.frame = NSRect(x: 0, y: 0, width: width, height: height)
            firstRun.needsLayout = true
        }
        let gutter = CGFloat(WindowLayout.gutter)
        let covered = model.overlay != nil || model.composer?.inline == false
        panelHandle.isHidden = !layout.column || covered
        panelHandle.frame = NSRect(x: card.frame.minX - gutter, y: inset, width: gutter, height: card.frame.height)
        listHandle.isHidden = layout.compact || list.isHidden || covered
        listHandle.frame = NSRect(x: card.frame.minX + listWidth - 4, y: inset, width: 9, height: card.frame.height)
        if slides && open {
            switch style(.drawer) {
            case .spring(let curve):
                for view in [drawer, sidebar] as [NSView] {
                    view.motionSlide(from: CGVector(dx: -(sidebarWidth + 24), dy: 0), curve: curve)
                }
                scrim.motionFadeIn(0.15)
            case .fade(let duration):
                for view in [scrim, drawer, sidebar] as [NSView] { view.motionFadeIn(duration) }
            case .instant: break
            }
        }
        overlay.frame = bounds
        let writing = model.composer?.inline == false
        let composes = writing != composerShown
        composerShown = writing
        let sent = model.sends != seenSends
        seenSends = model.sends
        if composes && !writing {
            // A sent message goes up and away; a closed one only sinks back.
            dismiss(newMessagePanel, by: CGVector(dx: 0, dy: sent ? -160 : 0), scale: sent ? 0.9 : 0.96,
                    style: style(sent ? .send : .composer))
        }
        newMessageScrim.isHidden = !writing
        newMessagePanel.isHidden = !writing
        newMessageScrim.frame = bounds
        let panel = NSSize(width: min(640, bounds.width - 168), height: min(620, bounds.height - 32))
        newMessagePanel.frame = NSRect(x: (bounds.width - panel.width) / 2, y: (bounds.height - panel.height) / 2,
                                       width: panel.width, height: panel.height)
        newMessage.frame = newMessagePanel.bounds
        newMessage.needsLayout = true
        if composes && writing {
            switch style(.composer) {
            case .spring(let curve):
                newMessagePanel.motionGrow(from: 0.96, curve: curve)
                newMessagePanel.motionFadeIn(0.12)
                newMessageScrim.motionFadeIn(0.12)
            case .fade(let duration):
                newMessagePanel.motionFadeIn(duration)
                newMessageScrim.motionFadeIn(duration)
            case .instant: break
            }
        }
        // Over the list, clear of the rail and its settings button.
        toast.frame = NSRect(x: card.frame.minX + 12, y: bounds.height - 68, width: toastWidth, height: 48)
        toastButton?.setFrameOrigin(NSPoint(x: toastWidth - (toastButton?.frame.width ?? 0) - 10, y: 10))
    }

    private func style(_ moment: Motion.Moment) -> Motion.Style {
        still || window == nil ? .instant : MotionSettings.style(moment)
    }

    /// Call while `view` is still shown: a copy of it leaves in its place.
    private func dismiss(_ view: NSView, by offset: CGVector, scale: CGFloat = 1, style: Motion.Style) {
        guard style != .instant, !view.isHidden, let ghost = MotionGhost(of: view) else { return }
        ghost.setFrameOrigin(view.frame.origin)
        addSubview(ghost, positioned: .below, relativeTo: toast)
        driver.leave(ghost, by: offset, scale: scale, style: style)
    }

    /// Above the toast. Only its coming and going move.
    private func updateHabit() {
        guard let offer = model.shownOffer else {
            if !habit.isHidden { dismiss(habit, by: CGVector(dx: 0, dy: 12), style: style(.toast)) }
            habit.isHidden = true
            return
        }
        let appears = habit.isHidden
        // It stays within the list, whatever it has to say.
        let column = list.convert(list.bounds, to: self)
        let width = max(0, min(360, column.width - 24))
        let height = habit.fill(offer, width: width)
        habit.frame = NSRect(x: column.minX + 12, y: bounds.height - 76 - height, width: width, height: height)
        habit.isHidden = false
        guard appears else { return }
        switch style(.toast) {
        case .spring(let curve):
            habit.motionSlide(from: CGVector(dx: 0, dy: 16), curve: curve)
            habit.motionFadeIn(0.18)
        case .fade(let duration): habit.motionFadeIn(duration)
        case .instant: break
        }
    }

    private var toastWidth: CGFloat {
        guard let current = model.toast else { return 340 }
        let wanted = Draw.width(current.text, Theme.font(13)) + (current.canUndo ? 124 : 36)
        return max(340, min(ceil(wanted), bounds.width - card.frame.minX - 24))
    }

    private func updateToast() {
        guard model.toast != toastShown else { return }
        // Only its coming and going move; the countdown changes the text every second.
        let appears = toastShown == nil
        if model.toast == nil { dismiss(toast, by: CGVector(dx: 0, dy: 12), style: style(.toast)) }
        toastShown = model.toast
        toastButton?.removeFromSuperview()
        toastButton = nil
        guard let current = model.toast else {
            toast.isHidden = true
            return
        }
        toast.isHidden = false
        // Wide enough for what it says, such as the day that is still open.
        toast.setFrameSize(NSSize(width: toastWidth, height: 48))
        toast.painter = { bounds in
            Draw.box(bounds, radius: 14, fill: Theme.line)
            Draw.box(bounds.insetBy(dx: 1, dy: 1), radius: 13, fill: Theme.panel)
            Draw.text(current.text, in: NSRect(x: 16, y: 0, width: bounds.width - (current.canUndo ? 120 : 32), height: bounds.height),
                      font: Theme.font(13), color: Theme.ink)
        }
        if current.canUndo {
            let button = Buttons.make(model.text.undo, key: "Z") { [model] in model.undo() }
            button.frame.origin = NSPoint(x: toastWidth - button.frame.width - 10, y: 10)
            toast.addSubview(button)
            toastButton = button
        }
        guard appears else { return }
        switch style(.toast) {
        case .spring(let curve):
            toast.motionSlide(from: CGVector(dx: 0, dy: 12), curve: curve)
            toast.motionFadeIn(0.12)
        case .fade(let duration): toast.motionFadeIn(duration)
        case .instant: break
        }
    }
}

/// The invisible strip over a divider that drags it.
final class PaneHandle: NSView {
    /// Mail is not refitted to every width on the way.
    static var dragging = false
    var onStart: () -> Void = {}
    var onDrag: (CGFloat) -> Void = { _ in }
    var onEnd: () -> Void = {}
    var onReset: () -> Void = {}
    private var from: CGFloat?

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { return onReset() }
        from = event.locationInWindow.x
        Self.dragging = true
        onStart()
    }

    override func mouseDragged(with event: NSEvent) {
        if let from { onDrag(event.locationInWindow.x - from) }
    }

    override func mouseUp(with event: NSEvent) {
        guard from != nil else { return }
        from = nil
        Self.dragging = false
        onEnd()
    }
}
