import Foundation
import MailCore

/// A card over the foot of the list: a rule or a bundle to be had. It waits and asks for nothing.
public struct Offer: Equatable, Sendable {
    public var id: String
    public var title: String
    public var body: String
    public var detail: String
    public var yes: String
    public var later: String
    public var never: String
}

public enum OfferAnswer: Sendable { case yes, later, never }

public struct BundleOffer: Equatable, Sendable {
    public var source: BundleSource
    public var count: Int
}

/// Bundles in the inbox list. A closed bundle is one row in `threads`; an open one is followed by its
/// threads. What acts on the row acts on all of them.
extension MailModel {
    public func isBundleOpen(_ key: ThreadKey) -> Bool { openBundles.contains(key) }

    /// Whether the row is a thread shown under an open bundle.
    public func isBundled(_ key: ThreadKey) -> Bool { bundleOf(key) != nil }

    func bundleOf(_ key: ThreadKey) -> ThreadKey? {
        bundles.first { $0.value.threads.contains { $0.key == key } }?.key
    }

    /// The cursor is on the row of a bundle, and nothing is marked.
    var onBundle: Bool { marked.isEmpty ? cursor?.isBundle == true : marked.contains(where: \.isBundle) }

    /// The row of the bundle under the cursor, for the pane beside the list.
    public var shownBundle: ThreadSummary? {
        cursor?.isBundle == true ? threads.first { $0.key == cursor } : nil
    }

    /// The threads a key of the list stands for.
    func unfolded(_ keys: [ThreadKey]) -> [ThreadKey] {
        guard !bundles.isEmpty else { return keys }
        var seen: Set<ThreadKey> = []
        return keys.flatMap { bundles[$0]?.threads.map(\.key) ?? [$0] }.filter { seen.insert($0).inserted }
    }

    /// The row of a bundle, made of its threads.
    private func header(_ bundle: MailBundle) -> ThreadSummary {
        let newest = bundle.threads[0]
        let unread = bundle.threads.contains(where: \.unread)
        let others = bundle.threads.dropFirst().prefix(3).map(\.subject).joined(separator: " · ")
        var row = ThreadSummary(
            accountID: bundle.accountID, threadID: ThreadKey.bundle(bundle.accountID, bundle.source.id).threadID,
            subject: newest.subject, snippet: others, from: bundle.source.name, date: newest.date,
            messageCount: bundle.threads.count, unread: unread, participants: [bundle.source.name],
            labelIDs: unread ? ["INBOX", "UNREAD"] : ["INBOX"])
        row.peerName = bundle.source.name
        row.peerEmail = newest.peerEmail
        return row
    }

    /// The inbox with the enabled sources collapsed. nil when nothing is to be bundled.
    func bundledThreads() throws -> [ThreadSummary]? {
        bundles = [:]
        let writing = Set(drafts.compactMap { draft in draft.threadID.map { ThreadKey(draft.accountID, $0) } })
        // Nor does one that came back because nobody answered.
        let fired = Set(followUps.values.filter { $0.firedAt != nil }.map(\.key))
        let found = try store.bundles(mailbox, accountID: scope, excluding: writing.union(fired))
        guard !found.isEmpty else { return nil }
        let members = Set(found.flatMap { $0.threads.map(\.key) })
        // As many more as are folded away, so the page stays full.
        let all = try store.threads(mailbox, accountID: scope, limit: limit + members.count)
        bundlesTruncated = all.count >= limit + members.count
        var rows = Array(all.filter { !members.contains($0.key) }.prefix(limit))
        var headers: [ThreadSummary] = []
        for bundle in found {
            let row = header(bundle)
            bundles[row.key] = bundle
            headers.append(row)
        }
        // What nobody answered stays in front, as the store put it.
        rows = rows.filter { fired.contains($0.key) } + (rows.filter { !fired.contains($0.key) } + headers).sorted { $0.date > $1.date }
        return rows.flatMap { row in
            openBundles.contains(row.key) ? [row] + (bundles[row.key]?.threads ?? []) : [row]
        }
    }

    /// Opens the bundle that hides a thread, when one does.
    func unfold(_ key: ThreadKey) {
        guard let header = bundleOf(key), !openBundles.contains(header),
              let index = threads.firstIndex(where: { $0.key == header }) else { return }
        openBundles.insert(header)
        threads.insert(contentsOf: bundles[header]?.threads ?? [], at: index + 1)
    }

    public func toggleBundle(_ key: ThreadKey) {
        guard bundles[key] != nil else { return }
        if openBundles.remove(key) == nil {
            openBundles.insert(key)
        } else if let cursor, bundleOf(cursor) == key {
            setCursor(key)
        }
        lastMove.note(.none)
        reload()
    }

    /// Space, right and left on a bundle. False leaves the key to whoever else wants it.
    func bundleKey(_ key: Key) -> Bool {
        guard let cursor else { return false }
        if cursor.isBundle {
            let open = openBundles.contains(cursor)
            switch key {
            case .character(" "): toggleBundle(cursor)
            case .right where !open, .left where open: toggleBundle(cursor)
            default: return false
            }
            return true
        }
        guard key == .left, let header = bundleOf(cursor) else { return false }
        toggleBundle(header)
        return true
    }

    public var canBundleSender: Bool {
        search == nil && bin == nil && !listsWriting && marked.isEmpty && cursor != nil
    }

    /// Whether the key would stop bundling rather than start.
    public var senderIsBundled: Bool {
        guard let cursor else { return false }
        if cursor.isBundle { return true }
        guard let source = try? store.bundleSource(of: cursor) else { return false }
        return bundleSettings.on.contains { $0.id == source.id }
    }

    public func bundleSender() {
        guard canBundleSender, let cursor else { return }
        let source: BundleSource?
        if cursor.isBundle {
            source = bundles[cursor]?.source
        } else {
            source = try? store.bundleSource(of: cursor)
        }
        guard let source else {
            toast = Toast(text: text.cannotBundle, canUndo: false)
            return onChange()
        }
        setBundled(source, !bundleSettings.on.contains { $0.id == source.id })
    }

    private func setBundled(_ source: BundleSource, _ on: Bool) {
        changeBundles { settings in
            settings.on.removeAll { $0.id == source.id }
            if on {
                settings.on.append(source)
                settings.never.remove(source.id)
            } else {
                // Taken back by hand, it is not offered again.
                settings.never.insert(source.id)
            }
        }
        bundleOffer = nil
        toast = Toast(text: on ? text.bundled(source.name) : text.unbundled(source.name), canUndo: false)
        lastMove.note(.none)
        reload()
    }

    private func changeBundles(_ change: (inout BundleSettings) -> Void) {
        attempt {
            var settings = try store.bundleSettings()
            change(&settings)
            try store.save(settings)
            bundleSettings = settings
        }
    }

    /// Looks for a sender worth offering among the rows of the inbox, off the main thread.
    func lookForBundle() {
        guard bundleOffer == nil, search == nil else { return }
        switch mailbox {
        case .inbox, .split: break
        default: return
        }
        let keys = threads.map(\.key).filter { !$0.isBundle }
        guard keys != bundleLooked else { return }
        bundleLooked = keys
        let found = FoundBundle()
        let now = now()
        background({ [store] in found.value = try store.bundleSuggestion(among: keys, now: now) }) { [weak self] error in
            guard let self, error == nil, bundleOffer == nil, let value = found.value else { return }
            bundleOffer = BundleOffer(source: value.source, count: value.count)
            onChange()
        }
    }

    /// The offer to draw, one at a time: a rule first.
    public var shownOffer: Offer? {
        guard settings == nil, editor == nil, overlay == nil, composer?.inline != false, !accounts.isEmpty else { return nil }
        if let habit {
            return Offer(id: habit.rule.id, title: text.habitTitle, body: habitText(habit),
                         detail: text.trialResult(habit.trial.matches.count, checked: habit.trial.checked, unknown: 0),
                         yes: text.habitCreate, later: text.habitLater, never: text.habitNever)
        }
        guard let offer = bundleOffer, search == nil else { return nil }
        switch mailbox {
        case .inbox, .split: break
        default: return nil
        }
        return Offer(id: "bundle:" + offer.source.id, title: text.bundleTitle,
                     body: text.bundleOffer(offer.source.name), detail: text.bundleCount(offer.count),
                     yes: text.bundleYes, later: text.habitLater, never: text.habitNever)
    }

    public func answerOffer(_ answer: OfferAnswer) {
        if habit != nil {
            switch answer {
            case .yes: createHabit()
            case .later: putOffHabit()
            case .never: refuseHabit()
            }
            return
        }
        guard let source = bundleOffer?.source else { return }
        bundleOffer = nil
        switch answer {
        case .yes: return setBundled(source, true)
        case .later:
            let until = now().addingTimeInterval(Habits.putOff)
            changeBundles { $0.later[source.id] = until }
        case .never: changeBundles { $0.never.insert(source.id) }
        }
        onChange()
    }
}

/// Carries a result back from background work.
private final class FoundBundle: @unchecked Sendable {
    var value: (source: BundleSource, count: Int)?
}
