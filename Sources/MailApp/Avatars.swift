import AppKit
import MailCore
import MailUI

/// Company icons as they arrive; asked for once each.
@MainActor
final class Icons {
    static let shared = Icons()
    /// Nil in the demo, which makes no requests.
    var store: IconStore?
    var arrived: () -> Void = {}
    private var images: [String: NSImage] = [:]
    private var asked: Set<String> = []

    func image(_ domain: String) -> NSImage? {
        if let image = images[domain] { return image }
        if let store, asked.insert(domain).inserted {
            Task {
                guard let data = await store.icon(domain), let image = NSImage(data: data), image.isValid else { return }
                images[domain] = image
                arrived()
            }
        }
        return nil
    }
}

extension Draw {
    @MainActor
    static func avatar(_ avatar: Avatar, in rect: NSRect) {
        let tint = avatar.tint.map(Theme.tint) ?? Theme.ownTint
        if avatar.calendar {
            box(rect, radius: 10, fill: tint)
            symbol("calendar", in: rect, size: 14, color: .white)
        } else if let domain = avatar.domain, let icon = Icons.shared.image(domain) {
            box(rect, radius: 10, fill: .white)
            icon.draw(in: rect.insetBy(dx: 6, dy: 6), from: .zero, operation: .sourceOver, fraction: 1,
                      respectFlipped: true, hints: nil)
        } else {
            box(rect, radius: 10, fill: tint)
            text(avatar.letters, in: rect, font: Theme.font(12, .semibold), color: .white, align: .center)
        }
    }
}
