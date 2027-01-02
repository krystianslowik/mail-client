import Foundation

/// Drafts somebody is working on in the window right now. A sync leaves those rows alone.
public final class HeldDrafts: @unchecked Sendable {
    private let lock = NSLock()
    private var open: String?
    private var timed: String?

    /// The draft in the composer.
    public func setOpen(_ id: String?) { lock.withLock { open = id } }
    /// The draft a new time is being picked for.
    public func setTimed(_ id: String?) { lock.withLock { timed = id } }
    func contains(_ id: String) -> Bool { lock.withLock { open == id || timed == id } }
}
