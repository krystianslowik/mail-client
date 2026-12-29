import Testing
import MailCore
@testable import MailUI

struct MailPageTests {
    @Test func writtenMailIsNotDesigned() {
        #expect(!MailPage.isDesigned("<div><b>FYI</b><ul><li style=\"color:rgb(34,34,34)\">punkt</li></ul></div>"))
        #expect(!MailPage.isDesigned("<span style=\"background-color: rgb(255, 255, 255)\">a</span>"))
        #expect(!MailPage.isDesigned("<p style=\"background:transparent !important\">a</p>"))
    }

    @Test func paintedMailIs() {
        #expect(MailPage.isDesigned("<table bgcolor=\"#f4f4f4\"><tr><td>a</td></tr></table>"))
        #expect(MailPage.isDesigned("<style>body { background-color: #222 }</style>"))
        #expect(MailPage.isDesigned("<div style='background: url(data:x) no-repeat'>a</div>"))
    }
}

struct InvitationStyleTests {
    @MainActor
    @Test func anInvitationFollowsTheApp() {
        let painted = "<table bgcolor=\"#f4f4f4\"><tr><td>a</td></tr></table>"
        var mail = Message(id: "m", threadID: "t", date: .distantPast, subject: "News", snippet: "",
                           labelIDs: [], participants: [:])
        #expect(MailModel.isDesigned(painted, of: mail))
        mail.subject = "Invitation: sync @ Tue Dec 1, 2026"
        #expect(!MailModel.isDesigned(painted, of: mail))
    }
}
