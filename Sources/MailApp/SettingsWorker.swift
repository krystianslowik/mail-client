import AppKit
import MailCore
import MailUI

extension SettingsView {
    func workerPage(_ column: Column) {
        let text = model.text
        column.add(Paragraph.make(text.workerNote, size: 12, color: Theme.ink2))
        let address = field(model.workerAddress, placeholder: "https://", label: text.workerAddressLabel) { [model] value in
            model.setWorkerAddress(value)
        } done: {}
        address.frame.size.width = 260
        let secret = Buttons.make(model.hasWorkerSecret ? text.changeKey : text.addKey) { [model] in model.askWorkerSecret() }
        let state = switch model.workerStatus {
        case .unknown: text.workerUnchecked
        case .reachable: text.workerReachable
        case .failed(let problem): problem
        }
        let check = Buttons.make(text.workerCheck) { [model] in model.checkWorker() }
        column.add(group([
            row(text.workerAddressLabel, control: address),
            row(text.workerSecretLabel, sub: model.hasWorkerSecret ? text.keySaved : text.keyMissing, control: secret),
            row(text.serverLabel, sub: state, control: check),
        ]), gap: 12)
        let accounts = model.accounts.filter { $0.capabilities.contains(.worker) }.map { account in
            let toggle = Segmented.make([text.on, text.off], selected: account.worker ? 0 : 1) { [model] index in
                model.update(account: account.id) { $0.worker = index == 0 }
            }
            var note = account.email
            if account.worker, case .reachable(let known) = model.workerStatus,
               !known.contains(where: { $0.lowercased() == account.email.lowercased() }) {
                note = text.workerNoToken
            }
            return row(model.displayName(account), sub: note, control: toggle)
        }
        if !accounts.isEmpty { column.add(group(accounts), gap: 16) }
    }
}
