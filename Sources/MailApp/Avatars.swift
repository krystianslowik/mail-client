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

    /// Nil in the demo too.
    var photos: PhotoStore?
    private var faces: [PhotoKey: NSImage] = [:]
    private var askedFaces: Set<PhotoKey> = []

    func photo(_ key: PhotoKey) -> NSImage? {
        if let image = faces[key] { return image }
        if let photos, askedFaces.insert(key).inserted {
            Task {
                guard let data = await photos.photo(key.account, key.email), let image = NSImage(data: data),
                      image.isValid else { return }
                faces[key] = image
                arrived()
            }
        }
        return nil
    }

    /// After the list of people or the permission changed.
    func forgetPhotos() {
        faces = [:]
        askedFaces = []
        arrived()
    }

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
        } else if let key = avatar.photo, let photo = Icons.shared.photo(key) {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).addClip()
            photo.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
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
