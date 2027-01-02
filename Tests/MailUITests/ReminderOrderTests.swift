import Foundation
import Testing
@testable import MailCore
@testable import MailUI

@MainActor struct ReminderOrderTests {
    @Test(arguments: [false, true]) func firedOnTop(bundle: Bool) throws {
        let h = try Harness()
        DemoMail.bundles(h.model, bundle: bundle)
        let key = ThreadKey("praca", "sent")
        try h.model.store.save("praca", Message(id: "sent", threadID: "sent", date: h.now.addingTimeInterval(-30 * 86_400),
            subject: "Pytanie", labelIDs: ["SENT"], participants: [.from: [Address(email: "praca@example.com")],
            .to: [Address(email: "ala@client.example")]], bodyText: "?"))
        try h.model.store.setFollowUp(key, .workingDays(1), now: h.now.addingTimeInterval(-20 * 86_400))
        try h.model.store.checkFollowUps("praca", now: h.now)
        h.model.reload()
        #expect(h.model.threads.firstIndex { $0.key == key } == 0, "of \(h.model.threads.count)")
    }
}
