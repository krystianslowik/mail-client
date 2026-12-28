import AppKit
import MailCore
import MailUI

extension ThreadPaneView {
    /// The question a rule's model could not answer, with the answers to give.
    func reviewCard(_ item: ReviewItem) -> any Sizing {
        let model = model
        let title = Paragraph.make(model.text.notSure(item.ruleName), size: 13, weight: .semibold)
        let question = Paragraph.make(item.question, size: 13, color: Theme.ink2)
        var buttons = model.reviewAnswers.map { answer in
            Buttons.make(answer.title, key: String(answer.key).uppercased()) { model.answerReview(answer.value) }
        }
        buttons.append(Buttons.make(model.text.changeRule, kind: .quiet) { model.showRules(item.ruleID) })
        let column = Column()
        column.insets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        column.add(title)
        column.add(question, gap: 6)
        // Choices can be many: they wrap.
        let flow = Flow(buttons)
        column.add(flow, gap: 12)
        return Boxed(column)
    }
}

/// Views side by side, on as many lines as they need.
final class Flow: NSView, Sizing {
    private let views: [NSView]
    override var isFlipped: Bool { true }

    init(_ views: [NSView]) {
        self.views = views
        super.init(frame: .zero)
        views.forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func place(_ width: CGFloat, move: Bool) -> CGFloat {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for view in views {
            if x > 0 && x + view.frame.width > width {
                x = 0
                y += line + 8
                line = 0
            }
            if move { view.frame.origin = NSPoint(x: x, y: y) }
            x += view.frame.width + 8
            line = max(line, view.frame.height)
        }
        return y + line
    }

    func height(for width: CGFloat) -> CGFloat { place(width, move: false) }

    override func layout() {
        super.layout()
        _ = place(bounds.width, move: true)
    }
}

/// A column in an outlined box.
final class Boxed: NSView, Sizing {
    private let column: Column
    override var isFlipped: Bool { true }

    init(_ column: Column) {
        self.column = column
        super.init(frame: .zero)
        addSubview(column)
    }

    required init?(coder: NSCoder) { fatalError() }

    func height(for width: CGFloat) -> CGFloat { column.height(for: width) }

    override func draw(_ dirtyRect: NSRect) {
        Draw.box(bounds, radius: 12, fill: Theme.line)
        Draw.box(bounds.insetBy(dx: 1, dy: 1), radius: 11, fill: Theme.page)
    }

    override func layout() {
        super.layout()
        column.frame = bounds
    }
}
