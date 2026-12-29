import Foundation
import Testing
@testable import MailCore
@testable import MailUI

struct IMAPFormTests {
    @Test func hostsAreGuessedUntilTypedOver() {
        var form = IMAPForm()
        form.email = "ola@example.com"
        #expect(form.imapHost == "imap.example.com" && form.smtpHost == "smtp.example.com")
        form.email = "ola@example.org"
        #expect(form.imapHost == "imap.example.org")
        form.smtpHost = "poczta.example.org"
        form.email = "ola@example.net"
        #expect(form.imapHost == "imap.example.net" && form.smtpHost == "poczta.example.org")
    }

    @Test func thePortFollowsTheEncryption() {
        var form = IMAPForm()
        form.imapSecurity = .startTLS
        form.smtpSecurity = .startTLS
        #expect(form.imapPort == "143" && form.smtpPort == "587")
        form.imapPort = "1143"
        form.imapSecurity = .tls
        #expect(form.imapPort == "1143")
    }

    @Test func onlyACompleteFormGivesASetup() {
        var form = IMAPForm()
        form.email = "Ola@Example.com"
        #expect(form.setup == nil)
        form.password = "p"
        #expect(form.setup?.imap.username == "Ola@Example.com" && form.setup?.id == "ola@example.com")
        form.smtpPort = "0"
        #expect(form.setup == nil)
    }

    @Test func microsoftIsSentToExchange() {
        var form = IMAPForm()
        form.password = "p"
        form.email = "ola@outlook.com"
        #expect(form.isMicrosoft && form.setup == nil)
        form.email = "ola@firma.example"
        form.imapHost = "outlook.office365.com"
        #expect(form.isMicrosoft && form.setup == nil)
        form.failed(IMAPSetup.Problem.microsoft, Language.pl.strings)
        #expect(form.error?.contains("Exchange") == true)
    }

    @Test func signingInAgainKeepsWhatWasThere() {
        var account = Account(id: "a@example.com", email: "a@example.com", needsLogin: true, slot: 0)
        account.kind = .imap
        account.server = ServerSettings(imap: .init(host: "h.example.com", port: 143, security: .startTLS, username: "ola"),
                                        smtp: .init(host: "s.example.com", port: 2525, security: .tls, username: "ola"))
        let form = IMAPForm(account: account)
        #expect(form.imapHost == "h.example.com" && form.imapPort == "143" && form.user == "ola")
        #expect(form.smtpPort == "2525" && form.smtpSecurity == .tls)
    }
}
