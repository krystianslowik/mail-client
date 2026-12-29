import AppKit
import MailUI

/// The offer of a rule or of a bundle, over the foot of the list. It waits there and asks for nothing.
final class HabitCard: NSView {
    private let model: MailModel
    private var shown: String?
    private var box: Boxed?
    private(set) var controls: [NSView] = []

    override var isFlipped: Bool { true }

    init(model: MailModel) {
        self.model = model
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Rebuilds what it says; returns how tall it is at this width.
    func fill(_ offer: Offer, width: CGFloat) -> CGFloat {
        let key = "\(offer.id)|\(model.language)|\(offer.detail)"
        if key != shown {
            shown = key
            box?.removeFromSuperview()
            let model = model
            let column = Column()
            column.insets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
            column.add(Paragraph.make(offer.title, size: 13, weight: .semibold))
            column.add(Paragraph.make(offer.body, size: 13), gap: 6)
            column.add(Paragraph.make(offer.detail, size: 12, color: Theme.ink2), gap: 4)
            controls = [
                Buttons.make(offer.yes, kind: .main) { model.answerOffer(.yes) },
                Buttons.make(offer.later) { model.answerOffer(.later) },
                Buttons.make(offer.never, kind: .quiet) { model.answerOffer(.never) },
            ]
            column.add(Flow(controls), gap: 12)
            let box = Boxed(column)
            addSubview(box)
            self.box = box
        }
        let height = box?.height(for: width) ?? 0
        box?.frame = NSRect(x: 0, y: 0, width: width, height: height)
        box?.needsLayout = true
        return height
    }
}
