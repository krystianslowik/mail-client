import Foundation
import Testing
@testable import MailCore
@testable import MailUI

private final class Icon: HTTPTransport, @unchecked Sendable {
    var asked: [String] = []
    var status = 200
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        asked.append(request.url.absoluteString)
        return HTTPResponse(status: status, body: Data("icon".utf8))
    }
}

struct AvatarTests {
    @Test func onlyACompanysOwnNameIsAskedFor() {
        #expect(SenderDomain.of("a@tracking-7f3a.mail.acme.com") == "acme.com")
        #expect(SenderDomain.of("a@biuro.firma.com.pl") == "firma.com.pl")
        #expect(SenderDomain.of("a@gmail.com") == nil)
        #expect(SenderDomain.of("kolega@ekipa.example.com", own: ["ja@example.com"]) == nil)
        for odd in ["a@localhost", "a@10.0.0.1", "a@../etc", "a@x.com/y", "bez-malpy", "a@żółć.pl"] {
            #expect(SenderDomain.of(odd) == nil)
        }
    }

    @Test func aDomainIsAskedOnceAndNoIsRemembered() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let web = Icon()
        let store = IconStore(directory: folder, transport: web)
        #expect(await store.icon("acme.com") != nil)
        #expect(await store.icon("acme.com") != nil)
        web.status = 404
        #expect(await store.icon("nic.com") == nil)
        #expect(await store.icon("nic.com") == nil)
        #expect(await store.icon("../zle") == nil)
        #expect(web.asked == ["https://icons.duckduckgo.com/ip3/acme.com.ico", "https://icons.duckduckgo.com/ip3/nic.com.ico"])
    }

    @MainActor
    @Test func lettersColoursAndCalendar() throws {
        #expect(MailModel.letters("Ala Maria Nowak") == "AN")
        #expect(MailModel.letters("jan.kowalski@example.com") == "JK")
        #expect(MailModel.letters("") == "?")
        #expect(MailModel.hash("a@example.com") == MailModel.hash("a@example.com"))
        #expect(MailModel.isInvitation("Invitation: sync @ Tue Dec 1, 2026"))
        #expect(!MailModel.isInvitation("Invitation: join our beta"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let model = MailModel(store: try DemoMail.store(now: now), now: { now })
        model.reload()
        #expect(model.threads.allSatisfy { model.avatar($0).domain == nil })
    }
}

extension AvatarTests {
    @MainActor
    @Test func aPhotoIsForAnAccountThatTurnedItOn() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let model = MailModel(store: try DemoMail.store(now: now), now: { now })
        model.reload()
        var effects: [Effect] = []
        model.onEffect = { effects.append($0) }
        #expect(model.threads.allSatisfy { model.avatar($0).photo == nil })
        let thread = try #require(model.threads.first { $0.peerEmail != nil })
        model.togglePhotos(thread.accountID)
        #expect(effects == [.enablePhotos(accountID: thread.accountID)])
        #expect(model.photos[thread.accountID] == .asking)
        model.setPhotos(thread.accountID, .on)
        #expect(model.avatar(thread).photo?.email == thread.peerEmail?.lowercased())
        model.togglePhotos(thread.accountID)
        #expect(effects.last == .disablePhotos(accountID: thread.accountID))
        #expect(model.avatar(thread).photo == nil)
    }
}
