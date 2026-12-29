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

    @MainActor
    @Test func aCalendarFileAloneDoesNotStripTheDesign() {
        let painted = "<table bgcolor=\"#f4f4f4\"><tr><td>Bilet</td></tr></table>"
        var mail = Message(id: "m", threadID: "t", date: .distantPast, subject: "Twój bilet", attachments: [
            MailCore.Attachment(partID: "1", filename: "lot.ics", mimeType: "text/calendar", size: 1, attachmentID: "a"),
        ])
        #expect(MailModel.isDesigned(painted, of: mail))
        mail.calendarMethod = "PUBLISH"
        #expect(MailModel.isDesigned(painted, of: mail))
        mail.calendarMethod = "REQUEST"
        #expect(!MailModel.isDesigned(painted, of: mail))
    }

    @Test func aWrittenMailCannotForceItsColours() {
        let mail = #"<style>p{color:#000 !important}</style><p style="color:#111!IMPORTANT">To !important</p>"#
            + "<div style='background:#fff ! /**/ important'>a</div>"
        #expect(MailPage.unforced(mail) == #"<style>p{color:#000 }</style><p style="color:#111">To !important</p>"#
            + "<div style='background:#fff '>a</div>")
        #expect(MailPage.document(mail, designed: true, remoteImages: false).hasSuffix(mail))
    }

    @Test func aMailCannotMakeItselfOnlyAsTallAsItsWindow() {
        for designed in [true, false] {
            let page = MailPage.document("<style>html,body{height:100%}</style>x", designed: designed, remoteImages: false)
            #expect(page.contains("html:root,html:root body{height:auto!important"))
        }
    }
}
