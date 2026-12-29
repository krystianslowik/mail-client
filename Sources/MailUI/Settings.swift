import Foundation
import MailCore

public enum SwipeAction: String, CaseIterable, Sendable {
    case archive, snooze, toggleRead, trash, folder, label, none
}

public enum AfterArchive: String, CaseIterable, Sendable {
    case next, previous, list
}

/// A folder or label as the settings list it: one name, whatever accounts have it.
public struct NamedLabel: Equatable, Sendable {
    public var name: String
    public var kind: LabelKind
    public var accountIDs: [String]
}

extension MailModel {
    public var shownAccount: Account? {
        accounts.first { $0.id == settingsAccount } ?? accounts.first
    }

    public func showAccount(_ id: String) {
        settingsAccount = id
        onChange()
    }

    /// Typed fields save without repainting; `quiet` false repaints for a picked colour or symbol.
    public func update(account id: String, quiet: Bool = false, _ change: (inout Account) -> Void) {
        guard var account = accounts.first(where: { $0.id == id }) else { return }
        let agent = account.agent
        change(&account)
        // A moved switch is a reason to try the server again.
        if account.agent != agent { agentServer = .off }
        attempt { try store.updateAccount(account) }
        if quiet {
            accounts = (try? store.accounts()) ?? accounts
        } else {
            reload()
        }
    }

    /// The button in the settings: asks, gives up asking, or turns off.
    public func togglePhotos(_ id: String) {
        switch photos[id] ?? .off {
        case .on, .asking:
            setPhotos(id, .off)
            onEffect(.disablePhotos(accountID: id))
        case .off, .failed:
            guard let account = accounts.first(where: { $0.id == id }) else { return }
            guard account.capabilities.contains(.colleaguePhotos) else { return }
            guard !PhotoStore.isConsumer(account.email) else { return setPhotos(id, .failed(.consumer)) }
            setPhotos(id, .asking)
            onEffect(.enablePhotos(accountID: id))
        }
    }

    public func setPhotos(_ id: String, _ state: PhotoState) {
        photos[id] = state
        onChange()
    }

    public func removeAccount(_ id: String) {
        closeComposer()
        onEffect(.removeAccount(id))
    }

    /// Called once the account's tokens and engine are gone.
    public func accountRemoved(_ id: String) {
        attempt { try store.removeAccount(id) }
        photos[id] = nil
        if settingsAccount == id { settingsAccount = nil }
        if defaultSender == id { defaultSender = nil }
        reload()
    }

    public var namedLabels: [NamedLabel] {
        var result: [NamedLabel] = []
        for account in accounts {
            for label in (try? store.labels(account.id)) ?? [] where !label.isSystem {
                if let index = result.firstIndex(where: { MailLabel.sameName($0.name, label.name) }) {
                    result[index].accountIDs.append(account.id)
                    if label.kind == .folder { result[index].kind = .folder }
                } else {
                    result.append(NamedLabel(name: label.name, kind: label.kind, accountIDs: [account.id]))
                }
            }
        }
        return result.sorted { (Folding.fold($0.name), $0.name) < (Folding.fold($1.name), $1.name) }
    }

    /// A new folder or label in every account that lacks it.
    public func addName(_ name: String, _ kind: LabelKind) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !namedLabels.contains(where: { MailLabel.sameName($0.name, name) }) else { return }
        onEffect(.createLabel(name: name, kind: kind, accountIDs: accounts.map(\.id), apply: false))
    }

    public func name(_ action: SwipeAction) -> String {
        switch action {
        case .archive: text.archive
        case .snooze: text.snooze
        case .toggleRead: text.readToggle
        case .trash: text.trashAction
        case .folder: text.folder
        case .label: text.labels
        case .none: text.nothing
        }
    }

    public func importSignature(_ accountID: String) {
        guard can(accountID, .serverSignature) else { return }
        onEffect(.importSignature(accountID: accountID))
    }

    /// Gmail keeps it as HTML; here it is plain text. An empty one leaves what is written.
    public func importedSignature(_ accountID: String, _ html: String) {
        let plain = HTMLText.plain(html)
        guard !plain.isEmpty else {
            toast = Toast(text: text.noGmailSignature, canUndo: false)
            return onChange()
        }
        signatureImports += 1
        update(account: accountID) { $0.signature = plain }
    }

    public func savePreferences() {
        onEffect(.savePreferences)
        onChange()
    }

    public func rebuild() {
        attempt { for account in accounts { try store.restartSync(account.id) } }
        onEffect(.rebuild)
    }
}
