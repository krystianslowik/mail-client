import Testing
@testable import MailCore
@testable import MailUI

@MainActor
struct MicrosoftSignInTests {
    @Test func aSignedOutAccountGoesBackToItsOwnProvider() throws {
        let store = try MailStore()
        try store.addAccount(id: "me@example.com", email: "me@example.com", kind: .microsoft)
        let model = MailModel(store: store)
        var effects: [Effect] = []
        model.onEffect = { effects.append($0) }
        model.reload()

        model.signIn(account: "me@example.com")
        #expect(effects == [.addMicrosoftAccount(email: "me@example.com")])
        // Trying again stays with Microsoft until the sign-in is over.
        model.setLogin(.failed("x"))
        model.signIn()
        model.setLogin(.idle)
        model.signIn()
        #expect(effects.suffix(2) == [.addMicrosoftAccount(email: nil), .addAccount])
    }
}
