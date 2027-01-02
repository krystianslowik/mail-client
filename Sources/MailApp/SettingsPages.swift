import AppKit
import MailCore
import MailUI

extension SettingsView {
    func accountsPage(_ column: Column) {
        let text = model.text
        let rows = model.accounts.map { account -> Fixed in
            let name = model.displayName(account)
            let tint = Theme.tint(account.color ?? account.slot), symbol = Theme.symbol(account.symbol ?? account.slot)
            let state = account.needsLogin ? text.signedOutState : text.synced
            let detail = "\(account.email) · \(state)"
            let row = Fixed.drawing(56) { bounds in
                let mark = NSRect(x: 12, y: 12, width: 32, height: 32)
                Draw.box(mark, radius: 10, fill: tint)
                Draw.symbol(symbol, in: mark, size: 13, color: .white)
                Draw.text(name, in: NSRect(x: 56, y: 11, width: bounds.width - 240, height: 17),
                          font: Theme.font(13, .semibold), color: Theme.ink)
                Draw.text(detail, in: NSRect(x: 56, y: 30, width: bounds.width - 240, height: 16),
                          font: Theme.font(12), color: Theme.ink2)
            }
            var buttons: [Fixed] = [Buttons.make(text.edit, kind: .quiet) { [model] in model.showAccount(account.id) }]
            if account.needsLogin {
                buttons.append(Buttons.make(text.signIn) { [model] in
                    if account.kind == .imap { model.addIMAP(account.id) } else { model.signIn(account: account.id) }
                })
            }
            row.onLayout = { bounds in
                var x = bounds.width - 12
                for button in buttons {
                    x -= button.frame.width
                    button.frame.origin = NSPoint(x: x, y: 14)
                    x -= 6
                }
            }
            buttons.forEach(row.addSubview)
            return row
        }
        if !rows.isEmpty { column.add(group(rows)) }
        if let account = model.shownAccount { column.add(group(details(account)), gap: 16) }
        column.add(buttonRow([
            Buttons.make(text.addAccount) { [model] in model.signIn(.gmail) },
            Buttons.make(text.addMicrosoftAccount) { [model] in model.signIn(.microsoft) },
            Buttons.make(text.menuAddIMAP, kind: .quiet) { [model] in model.addIMAP() },
        ]), gap: 16)
    }

    private func details(_ account: Account) -> [Fixed] {
        let text = model.text
        let name = field(account.name, placeholder: model.displayName(account), label: text.nameOnRail) { [model] value in
            model.update(account: account.id, quiet: true) { $0.name = value }
        } done: { [model] in
            model.reload()
        }
        let colors = swatches(count: Theme.accountTints.count, selected: account.color ?? account.slot,
                              label: text.colorLabel) { bounds, index, selected in
            if selected { Draw.box(bounds, radius: 8, fill: Theme.f1) }
            Draw.box(bounds.insetBy(dx: 4, dy: 4), radius: 6, fill: Theme.tint(index))
        } choose: { [model] index in
            model.update(account: account.id) { $0.color = index }
        }
        let symbols = swatches(count: Theme.accountSymbols.count, selected: account.symbol ?? account.slot,
                               label: text.symbolLabel) { bounds, index, selected in
            if selected { Draw.box(bounds, radius: 8, fill: Theme.f1) }
            Draw.symbol(Theme.symbol(index), in: bounds, size: 13, color: Theme.ink)
        } choose: { [model] index in
            model.update(account: account.id) { $0.symbol = index }
        }
        let remove = Buttons.make(text.removeAccount) { [weak self] in self?.confirmRemoval(account) }
        var rows = [row(text.nameOnRail, control: name), row(text.colorLabel, control: colors),
                    row(text.symbolLabel, control: symbols)]
        if account.capabilities.contains(.colleaguePhotos) { rows.append(photosRow(account)) }
        rows.append(row(text.removeFromMac, sub: account.kind == .gmail ? text.gmailUnchanged : text.serverUnchanged,
                        control: remove))
        return rows
    }

    private func photosRow(_ account: Account) -> Fixed {
        let text = model.text, state = model.photos[account.id] ?? .off
        let note = switch state {
        case .off: text.photosNote
        case .asking: text.photosAsking
        case .on: text.photosShown
        case .failed(let problem): text.photoProblem(problem)
        }
        let title = switch state {
        case .off, .failed: text.turnOn
        case .asking: text.cancel
        case .on: text.turnOff
        }
        return row(text.photosLabel, sub: note, control: Buttons.make(title) { [model] in model.togglePhotos(account.id) })
    }

    private func confirmRemoval(_ account: Account) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = model.text.removeQuestion(account.email)
        alert.informativeText = model.text.removeConfirm
        alert.addButton(withTitle: model.text.remove).hasDestructiveAction = true
        alert.addButton(withTitle: model.text.cancel)
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.model.removeAccount(account.id) }
        }
    }

    func labelsPage(_ column: Column) {
        let text = model.text
        column.add(Paragraph.make(text.folderHint, size: 13, color: Theme.ink2))
        if model.accounts.contains(where: { $0.kind == .imap }) {
            column.add(Paragraph.make(text.imapLabelsLocal, size: 13, color: Theme.ink2), gap: 8)
        }
        let tints = Dictionary(uniqueKeysWithValues: model.accounts.map { ($0.id, Theme.tint($0.color ?? $0.slot)) })
        let rows = model.namedLabels.map { label -> Fixed in
            let dots = label.accountIDs.compactMap { tints[$0] }
            let kind = Segmented.make([text.labelKind, text.folder], selected: label.kind == .folder ? 1 : 0) { [model] index in
                model.setKind(label.name, index == 1 ? .folder : .label)
            }
            let row = Fixed.drawing(44) { bounds in
                Draw.symbol(label.kind == .folder ? "folder" : "tag", in: NSRect(x: 12, y: 0, width: 16, height: 44),
                            size: 12, color: Theme.ink2)
                let room = max(0, bounds.width - 60 - kind.frame.width - 90)
                Draw.text(label.name, in: NSRect(x: 36, y: 0, width: room, height: 44), font: Theme.font(13), color: Theme.ink)
                var x = bounds.width - kind.frame.width - 30
                for tint in dots.reversed() {
                    Draw.box(NSRect(x: x, y: 18, width: 8, height: 8), radius: 4, fill: tint)
                    x -= 12
                }
            }
            row.onLayout = { bounds in
                kind.frame.origin = NSPoint(x: bounds.width - kind.frame.width - 12, y: 8)
            }
            row.addSubview(kind)
            return row
        }
        if !rows.isEmpty { column.add(group(rows), gap: 16) }
        column.add(buttonRow([
            Buttons.make(text.newFolder) { [weak self] in self?.askName(.folder) },
            Buttons.make(text.newLabel) { [weak self] in self?.askName(.label) },
        ]), gap: 16)
    }

    private func askName(_ kind: LabelKind) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = kind == .folder ? model.text.newFolder : model.text.newLabel
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        alert.accessoryView = input
        alert.addButton(withTitle: model.text.create_)
        alert.addButton(withTitle: model.text.cancel)
        alert.window.initialFirstResponder = input
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.model.addName(input.stringValue, kind) }
        }
    }

    func writingPage(_ column: Column) {
        let text = model.text
        let times = [0, 5, 10, 30]
        let undo = Segmented.make(times.map { "\($0) s" }, selected: times.firstIndex(of: model.undoSeconds) ?? 2) { [model] index in
            model.undoSeconds = times[index]
            model.savePreferences()
        }
        let ids = model.accounts.map(\.id)
        let sender = popUp([text.currentAccount] + model.accounts.map(\.email),
                           selected: ids.firstIndex { $0 == model.defaultSender }.map { $0 + 1 } ?? 0,
                           label: text.defaultSender) { [model] index in
            model.defaultSender = index == 0 ? nil : ids[index - 1]
            model.savePreferences()
        }
        let quote = Segmented.make([text.on, text.off], selected: model.quoteReplies ? 0 : 1) { [model] index in
            model.quoteReplies = index == 0
            model.savePreferences()
        }
        column.add(group([row(text.undoTime, control: undo), row(text.defaultSender, control: sender),
                          row(text.quoteSetting, control: quote)]))
        guard let account = model.shownAccount else { return }
        let shown = ids.firstIndex(of: account.id) ?? 0
        let picker: NSView = ids.count <= MailModel.accountsInRow
            ? Segmented.make(model.accounts.map(model.displayName), selected: shown) { [model] in model.showAccount(ids[$0]) }
            : popUp(model.accounts.map(\.email), selected: shown, label: text.signatureLabel) { [model] in model.showAccount(ids[$0]) }
        column.add(group([row(text.signatureLabel, control: picker)]), gap: 16)
        column.add(editor(account), gap: 8)
        if account.capabilities.contains(.serverSignature) {
            column.add(buttonRow([Buttons.make(text.importSignature) { [model] in model.importSignature(account.id) }]), gap: 8)
        }
    }

    func dataPage(_ column: Column) {
        let text = model.text
        let size = ByteCountFormatter.string(fromByteCount: model.databaseSize, countStyle: .file)
        let show = Buttons.make("\(size) · \(text.showInFinder)", kind: .quiet) { [model] in model.onEffect(.revealData) }
        let again = Buttons.make(text.rebuildButton) { [model] in model.rebuild() }
        column.add(group([row(text.databaseOnMac, sub: text.fileVaultOnly, control: show),
                          row(text.downloadAgain, control: again)]))
    }
}
