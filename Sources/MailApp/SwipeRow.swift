import AppKit
import MailUI

/// What a sideways swipe over a row would do.
struct SwipeOffer {
    var title: String
    var symbol: String
    var color: NSColor
    var run: () -> Void
}

/// Decides what a two finger drag is, and how far it has come. A row is let go past `commit` to act,
/// which is much less than the system's row actions ask for.
struct SwipeTracking {
    static let commit: CGFloat = 64
    /// Past the commit point the row follows at this rate.
    static let drag: CGFloat = 0.35

    private(set) var travel: CGFloat = 0

    var offset: CGFloat {
        let beyond = max(0, abs(travel) - Self.commit)
        return (min(abs(travel), Self.commit) + beyond * Self.drag) * (travel < 0 ? -1 : 1)
    }

    var armed: Bool { abs(travel) >= Self.commit }

    mutating func move(by delta: CGFloat) { travel += delta }
}

/// The tile behind a row that is being swiped, in the space the row has left.
@MainActor
enum SwipeTile {
    static func draw(_ offer: SwipeOffer, offset: CGFloat, armed: Bool, in card: NSRect) {
        let width = abs(offset) - 6
        guard width > 0 else { return }
        let tile = NSRect(x: offset > 0 ? card.minX : card.maxX - width, y: card.minY, width: width, height: card.height)
        // Quiet until letting go would act; then it takes the action's colour.
        Draw.box(tile, radius: 14, fill: armed ? offer.color : Theme.f1)
        guard width >= 24 else { return }
        let ink = armed ? NSColor.white : Theme.ink2
        let size: CGFloat = armed ? 17 : 15
        let showsTitle = width >= 56
        Draw.symbol(offer.symbol, in: NSRect(x: tile.minX, y: tile.midY - (showsTitle ? 18 : 10), width: width, height: 20),
                    size: size, color: ink)
        if showsTitle {
            Draw.text(offer.title, in: NSRect(x: tile.minX + 2, y: tile.midY + 6, width: width - 4, height: 14),
                      font: Theme.font(10, .semibold), color: ink, align: .center)
        }
    }
}
