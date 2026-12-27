import AppKit
import MailUI

/// Window content: sidebar, then a card with the list and the thread.
final class RootView: NSView {
    private let model: MailModel
    private let sidebar: SidebarView
    private let card = Canvas()
    let list: ThreadListView
    let pane: ThreadPaneView
    private let separator = Canvas.drawing { bounds in
        Theme.line.setFill()
        bounds.fill()
    }
    let overlay: OverlayView
    private let toast = Canvas()
    private var toastButton: NSView?
    private var toastShown: Toast?

    override var isFlipped: Bool { true }

    init(model: MailModel) {
        self.model = model
        sidebar = SidebarView(model: model)
        list = ThreadListView(model: model)
        pane = ThreadPaneView(model: model)
        overlay = OverlayView(model: model)
        super.init(frame: .zero)
        card.painter = { bounds in
            Draw.box(bounds, radius: 10, fill: Theme.line)
            Draw.box(bounds.insetBy(dx: 1, dy: 1), radius: 9, fill: Theme.page)
        }
        addSubview(sidebar)
        addSubview(card)
        for view in [list, separator, pane] { card.addSubview(view) }
        addSubview(toast)
        addSubview(overlay)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSGradient(starting: Theme.backgroundTop, ending: Theme.backgroundBottom)?.draw(in: bounds, angle: 90)
    }

    func update() {
        layoutColumns()
        sidebar.update()
        list.update()
        pane.update()
        overlay.update()
        updateToast()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        layoutColumns()
        list.update()
        pane.update()
        overlay.frame = bounds
    }

    private func layoutColumns() {
        let showSidebar = model.sidebarVisible && bounds.width >= 900
        sidebar.isHidden = !showSidebar
        sidebar.frame = NSRect(x: 0, y: 0, width: 230, height: bounds.height)
        let left: CGFloat = showSidebar ? 230 : 10
        card.frame = NSRect(x: left, y: 10, width: max(0, bounds.width - left - 10), height: max(0, bounds.height - 20))
        let width = card.frame.width, height = card.frame.height
        let compact = width < 720
        let listWidth: CGFloat = width < 900 ? 320 : 360
        pane.compact = compact
        pane.narrow = (compact ? width : width - listWidth) < 560
        // The window buttons overlap the first column when there is no sidebar.
        list.leadingInset = showSidebar ? 0 : 66
        pane.leadingInset = compact && !showSidebar ? 66 : 0
        if compact {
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
        overlay.frame = bounds
        toast.frame = NSRect(x: 20, y: bounds.height - 68, width: 340, height: 48)
    }

    private func updateToast() {
        guard model.toast != toastShown else { return }
        toastShown = model.toast
        toastButton?.removeFromSuperview()
        toastButton = nil
        guard let current = model.toast else {
            toast.isHidden = true
            return
        }
        toast.isHidden = false
        toast.painter = { bounds in
            Draw.box(bounds, radius: 14, fill: Theme.line)
            Draw.box(bounds.insetBy(dx: 1, dy: 1), radius: 13, fill: Theme.panel)
            Draw.text(current.text, in: NSRect(x: 16, y: 0, width: bounds.width - (current.canUndo ? 120 : 32), height: bounds.height),
                      font: Theme.font(13), color: Theme.ink)
        }
        if current.canUndo {
            let button = Buttons.make("Cofnij", key: "Z") { [model] in model.undo() }
            button.frame.origin = NSPoint(x: 340 - button.frame.width - 10, y: 10)
            toast.addSubview(button)
            toastButton = button
        }
    }
}
