import Foundation
import MailCore
import MailUI
import Testing

@MainActor
struct CapabilityTests {
    @Test func whatAnAccountCannotDoIsNotOffered() throws {
        let store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com", kind: .imap,
                             server: ServerSettings(missing: [.archive]))
        try store.save("me", Message(id: "m1", threadID: "t1", date: Date(), labelIDs: ["INBOX"]))
        let model = MailModel(store: store)
        var effects: [Effect] = []
        model.onEffect = { effects.append($0) }
        model.reload()
        #expect(!model.isEnabled(.archive) && model.isEnabled(.star) && !model.canOpenOnWeb)
        model.archive()
        model.openInGmail()
        #expect(model.threads.count == 1)
        model.show(.commands)
        let titles = model.overlayRows.map(\.title)
        #expect(!titles.contains(model.text.archive) && !titles.contains(model.text.openInGmail))
        #expect(!effects.contains { if case .open = $0 { true } else { false } })
    }
}
