import Foundation
import Testing
@testable import MailCore

private struct Fixed: AccessTokenProvider {
    func accessToken() async throws -> String { "token" }
    func invalidate() async {}
}

private final class Log: @unchecked Sendable {
    var waits: [Double] = []
    var arrived: [String] = []
}

struct GraphTests {
    private let store: MailStore
    private let server = FakeGraph()
    private let log = Log()
    private let provider: GraphProvider
    /// 2026-12-21T00:00:00Z
    private static let now = Date(timeIntervalSince1970: 1_797_811_200)

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "me@example.com", email: "me@example.com", kind: .microsoft)
        let log = log
        provider = GraphProvider(accountID: "me@example.com", email: "me@example.com",
                                 capabilities: ProviderKind.microsoft.capabilities, store: store,
                                 transport: server, tokens: Fixed(),
                                 sleep: { log.waits.append($0) }, now: { Self.now })
    }

    private var me: String { "me@example.com" }

    private func sync() async throws {
        let log = log
        try await SyncEngine(accountID: me, store: store, client: provider, pageSize: 2, now: { Self.now },
                             arrived: { log.arrived += $0.map(\.id) }).sync()
    }

    private func labels(_ id: String) throws -> Set<String>? { try store.message(me, id)?.labelIDs }

    private func seed() {
        server.add(.init(id: "a", folder: "f-inbox", header: "<a@example.com>", unread: true))
        server.add(.init(id: "b", folder: "f-sent", header: "<b@example.com>", references: "<a@example.com>",
                         asProperties: true, from: "me@example.com"))
        server.add(.init(id: "c", folder: "f-sub", header: "<c@example.com>"))
        server.add(.init(id: "d", folder: "f-deleted", header: "<d@example.com>"))
    }

    @Test func whatHappensDuringTheFirstListingIsSeen() async throws {
        seed()
        let server = server, flag = Log()
        try await SyncEngine(accountID: me, store: store, client: provider, pageSize: 2, progress: { p in
            guard p.phase == .recent, flag.arrived.isEmpty else { return }
            flag.arrived = ["x"]
            server.mails["a"]!.unread = false
            server.move("a", to: "f-proj")
            server.delete("c")
        }, now: { Self.now }).sync()
        try await sync()
        try await sync()
        #expect(try labels("a") == ["f-proj"])
        #expect(try labels("c") == nil)
    }

    @Test func aFullSyncMapsFoldersThreadsAndCursors() async throws {
        seed()
        try await sync()
        #expect(try labels("a") == ["INBOX", "UNREAD"])
        #expect(try labels("b") == ["SENT"])
        #expect(try labels("c") == ["f-sub"])
        #expect(try labels("d") == ["TRASH"])
        #expect(try store.labels(me).map(\.name).sorted() == ["Projekty", "Projekty/Alfa"])
        // By the headers: the reply in Sent has them as MAPI properties only.
        #expect(try store.message(me, "a")?.threadID == store.message(me, "b")?.threadID)
        #expect(try store.message(me, "a")?.listID == "<lista.example.com>")
        #expect(try store.message(me, "a")?.participants[.from] == [Address(name: "Ola Test", email: "ola@example.com")])
        #expect(try store.message(me, "a")?.bodyText?.contains("tekst") == true)
        #expect(try store.mailboxes(me).allSatisfy { $0.cursor?.contains("$deltatoken") == true })
        #expect(server.requests.allSatisfy { $0.headers["Prefer"]?.contains("IdType=\"ImmutableId\"") == true })
        #expect(server.requests.allSatisfy { $0.url.host == "graph.microsoft.com" })
    }

    @Test func aMoveIsNotADeletionAndArrivalsSurviveAFailedRun() async throws {
        seed()
        try await sync()
        server.move("a", to: "f-proj")
        server.delete("c")
        server.add(.init(id: "n", folder: "f-inbox", header: "<n@example.com>", unread: true,
                         received: "2026-12-21T00:01:00Z"))
        // Fails after the delta round, before anything is stored.
        server.failures = [("/attachments", HTTPResponse(status: 418))]
        server.mails["n"]!.attachments = [["id": "x", "name": "x.txt", "contentType": "text/plain", "size": 4]]
        await #expect(throws: ProviderError.self) { try await sync() }
        try await sync()
        #expect(try labels("a") == ["f-proj", "UNREAD"])
        #expect(try store.message(me, "c") == nil)
        #expect(try labels("n") == ["INBOX", "UNREAD"])
        #expect(log.arrived == ["n"])
        #expect(try store.message(me, "n")?.attachments.map(\.filename) == ["x.txt"])
    }

    @Test func anOldMessageThatOnlyChangedIsNoArrival() async throws {
        seed()
        try await sync()
        let changes = try await provider.changes(since: try #require(store.syncState(me).historyID))
        #expect(changes.added.isEmpty && changes.deleted.isEmpty)
        server.move("a", to: "f-junk")
        try await sync()
        #expect(try labels("a") == ["SPAM", "UNREAD"])
        #expect(log.arrived.isEmpty)
    }

    @Test func anExpiredDeltaLinkStartsOverAndAnExpiredPageRestarts() async throws {
        seed()
        server.failures = [("$skiptoken", HTTPResponse(status: 410))]
        server.add(.init(id: "a2", folder: "f-inbox", header: "<a2@example.com>"))
        try await sync()
        #expect(try store.message(me, "a2") != nil)
        server.failures = [("$deltatoken", HTTPResponse(status: 410))]
        server.delete("a2")
        try await sync()
        #expect(try store.message(me, "a2") == nil && store.message(me, "a") != nil)
    }

    @Test func throttlingWaitsAsAsked() async throws {
        seed()
        server.failures = [("/me/mailFolders?", HTTPResponse(status: 429, headers: ["retry-after": "11"]))]
        server.throttled = ["a"]
        try await sync()
        #expect(log.waits == [11, 7])
        #expect(try store.message(me, "a") != nil)
    }

    @Test func linksOutsideGraphAreNotFollowed() async throws {
        seed()
        let body = #"{"value":[],"@odata.nextLink":"https://graph.microsoft.com.evil.example/x"}"#
        server.failures = [("/me/mailFolders?", HTTPResponse(status: 200, body: Data(body.utf8)))]
        await #expect(throws: ProviderError.self) { try await sync() }
        #expect(server.requests.allSatisfy { $0.url.host == "graph.microsoft.com" })
        for bad in ["http://graph.microsoft.com/v1.0/me", "https://u@graph.microsoft.com/", "https://graph.microsoft.com:8443/"] {
            #expect(GraphClient.allowed(bad, hosts: ["graph.microsoft.com"]) == nil)
        }
    }

    @Test func changesBecomeFlagsAndMoves() async throws {
        seed()
        try await sync()
        try store.apply(me, messageIDs: ["a"], add: ["STARRED"], remove: ["UNREAD", "INBOX"])
        try await sync()
        #expect(server.mails["a"]!.folder == "f-archive" && server.mails["a"]!.flagged && !server.mails["a"]!.unread)
        #expect(try labels("a") == ["STARRED"])
        try store.apply(me, messageIDs: ["a"], add: ["TRASH"])
        try await sync()
        #expect(server.mails["a"]!.folder == "f-deleted")
        try store.apply(me, messageIDs: ["a"], add: ["INBOX"], remove: ["TRASH"])
        try await sync()
        #expect(server.mails["a"]!.folder == "f-inbox")
        try store.apply(me, messageIDs: ["c"], add: ["f-proj"], remove: ["f-sub"])
        try await sync()
        #expect(server.mails["c"]!.folder == "f-proj")
        #expect(try store.pendingChanges(me).isEmpty)
    }

    @Test func foldersAreCreatedAndLabelsStayLocal() async throws {
        let folder = try await provider.createLabel("Nowy", kind: .folder)
        #expect(folder.id == "f-new")
        await #expect(throws: ProviderError.self) { _ = try await provider.createLabel("Nowy", kind: .folder) }
        #expect(try await provider.createLabel("Etykieta", kind: .label).isLocal)
    }

    private func outgoing(_ files: [OutgoingMIME.File] = []) -> OutgoingMessage {
        var draft = Draft(accountID: me, to: [Address(email: "ola@example.com")], bcc: [Address(email: "u@example.com")],
                          subject: "Re: Temat", body: "tak", inReplyTo: "<a@example.com>", references: "<a@example.com>")
        draft.rfcMessageID = "<moja'@example.com>"
        return OutgoingMessage(draft: draft, from: Address(email: me), files: files)
    }

    @Test func aDraftIsReplacedSentOnceAndNeverDeletedAfter() async throws {
        let first = try await provider.saveDraft(id: nil, message: outgoing())
        let second = try await provider.saveDraft(id: first.id, message: outgoing())
        #expect(server.mails[first.id] == nil && first.id != second.id)
        let mime = server.mails[second.id]!.mime
        #expect(mime.contains("References: <a@example.com>") && mime.contains("Bcc: u@example.com"))
        #expect(try await provider.draftID(holding: second.messageID) == second.id)
        try await provider.send(draftID: second.id) { outgoing() }
        #expect(server.mails[second.id]!.folder == "f-sent")
        // The same id is now the sent mail.
        await #expect(throws: ProviderError.notFound) { try await provider.deleteDraft(second.id) }
        await #expect(throws: ProviderError.notFound) { _ = try await provider.saveDraft(id: second.id, message: outgoing()) }
        await #expect(throws: ProviderError.notFound) { try await provider.send(draftID: second.id) { outgoing() } }
        #expect(server.mails[second.id] != nil)
        #expect(try await provider.sendStatus(draftID: second.id, rfcMessageID: "<x@example.com>") == .sent)
        #expect(try await provider.sendStatus(draftID: nil, rfcMessageID: "<moja'@example.com>") == .unknown)
        #expect(server.requests.last!.url.query!.removingPercentEncoding!.contains("'<moja''@example.com>'"))
    }

    @Test func aSendWithoutAnAnswerIsUnknownAndAThrottledOneNotSent() async throws {
        let draft = try await provider.saveDraft(id: nil, message: outgoing())
        server.failures = [("/send", HTTPResponse(status: 503))]
        await #expect(throws: ProviderError.http(503, "")) { try await provider.send(draftID: draft.id) { outgoing() } }
        // Still a draft proves nothing.
        #expect(try await provider.sendStatus(draftID: draft.id, rfcMessageID: "<moja'@example.com>") == .unknown)
        server.failures = Array(repeating: ("/send", HTTPResponse(status: 429)), count: 7)
        await #expect(throws: ProviderError.notSent("")) { try await provider.send(draftID: draft.id) { outgoing() } }
    }

    @Test func aLargeFileIsUploadedInPartsWithoutTheToken() async throws {
        let file = OutgoingMIME.File(filename: "film.bin", mimeType: "application/octet-stream",
                                     data: Data(count: GraphProvider.chunk * 2 + 5))
        let saved = try await provider.saveDraft(id: nil, message: outgoing([file]))
        #expect(!server.mails[saved.id]!.mime.contains("film.bin"))
        let puts = server.requests.filter { $0.method == "PUT" }
        #expect(puts.map { $0.body!.count } == [GraphProvider.chunk, GraphProvider.chunk, 5])
        #expect(puts.allSatisfy { $0.headers["Authorization"] == nil && $0.url.host == "outlook.office.com" })
        #expect(puts.last!.headers["Content-Range"] == "bytes 6553600-6553604/6553605")

        server.uploadURL = "https://evil.example/upload"
        await #expect(throws: ProviderError.self) { _ = try await provider.saveDraft(id: nil, message: outgoing([file])) }
        // The half made draft does not stay.
        #expect(server.mails.count == 1)
        #expect(!server.requests.contains { $0.url.host == "evil.example" })
    }

    @Test func inlinePicturesAreListedAndAttachmentsDownloaded() async throws {
        server.add(.init(id: "i", folder: "f-inbox", header: "<i@example.com>", html: #"<img src="cid:logo">"#,
                         attachments: [["id": "p1", "@odata.type": "#microsoft.graph.fileAttachment", "name": "logo.png",
                                        "contentType": "image/png", "size": 9, "isInline": true, "contentId": "logo"],
                                       ["id": "p2", "@odata.type": "#microsoft.graph.referenceAttachment", "name": "chmura"]]))
        try await sync()
        let part = try #require(try store.message(me, "i")?.attachments.first)
        #expect(try store.message(me, "i")?.attachments.count == 1)
        #expect(part.contentID == "logo" && part.mimeType == "image/png")
        #expect(try await provider.attachment(part, of: "i").data == Data("plik p1".utf8))
    }

    @Test func meetingMailHandsOverItsCalendarPart() async throws {
        let ics = "BEGIN:VCALENDAR\r\nMETHOD:REQUEST\r\nEND:VCALENDAR"
        let mime = "Content-Type: multipart/alternative;\r\n boundary=\"b1\"\r\n\r\n--b1\r\nContent-Type: text/plain\r\n\r\n"
            + "tekst\r\n--b1\r\nContent-Type: text/calendar; method=REQUEST\r\nContent-Transfer-Encoding: base64\r\n\r\n"
            + Data(ics.utf8).base64EncodedString() + "\r\n--b1--\r\n"
        server.add(.init(id: "m", folder: "f-inbox", header: "<m@example.com>", mime: mime,
                         type: "#microsoft.graph.eventMessageRequest"))
        try await sync()
        let message = try #require(try store.message(me, "m"))
        #expect(message.calendarMethod == "REQUEST")
        let part = try #require(message.attachments.first)
        #expect(part.mimeType == "text/calendar")
        #expect(try await provider.attachment(part, of: "m").data == Data(ics.utf8))
        // Not every request lands on the calendar scope: only the message itself is read.
        #expect(!server.requests.contains { $0.url.path.contains("/event") })
    }

    @Test func aFileThatDoesNotFitARequestGoesApart() async throws {
        let file = OutgoingMIME.File(filename: "a.bin", mimeType: "application/octet-stream", data: Data(count: 2_400_000))
        let saved = try await provider.saveDraft(id: nil, message: outgoing([file]))
        #expect(!server.mails[saved.id]!.mime.contains("a.bin"))
        #expect(server.requests.allSatisfy { ($0.body?.count ?? 0) < 4_000_000 })
        #expect(server.mails[saved.id]!.attachments.count == 1)
    }

    @Test func aBinnedFolderRelabelsItsMailEvenAfterAFailedRun() async throws {
        seed()
        try await sync()
        let index = server.folders.firstIndex { $0.id == "f-sub" }!
        server.folders[index].parent = "f-deleted"
        server.failures = [("f-sub/messages/delta", HTTPResponse(status: 418))]
        await #expect(throws: ProviderError.self) { try await sync() }
        try await sync()
        #expect(try labels("c") == ["TRASH"])
        server.folders[index].parent = "f-proj"
        try await sync()
        #expect(try labels("c") == ["f-sub"])
    }

    @Test func aThreadIsFiledTrashedAndUndoneWithoutLosingTheReply() async throws {
        seed()
        try await sync()
        let actions = MailActions(store: store)
        let key = ThreadKey(me, try #require(try store.message(me, "a")).threadID)
        _ = try actions.move([key], toFolder: "Projekty")
        try await sync()
        #expect(server.mails["a"]!.folder == "f-proj" && server.mails["b"]!.folder == "f-sent")
        let trashed = try actions.trash([key])
        try await sync()
        #expect(server.mails["a"]!.folder == "f-deleted" && server.mails["b"]!.folder == "f-deleted")
        #expect(try labels("b") == ["TRASH", "SENT"])
        try store.revert(trashed)
        try await sync()
        #expect(server.mails["a"]!.folder == "f-proj" && server.mails["b"]!.folder == "f-sent")
    }

    @Test func goneParentsReadTheFolderTreeOnce() async throws {
        for index in 0..<30 { server.add(.init(id: "g\(index)", folder: "f-inbox", header: "<g\(index)@example.com>")) }
        _ = try await provider.labels()
        for index in 0..<30 { server.mails["g\(index)"]!.folder = "f-recoverable" }
        server.requests = []
        #expect(try await provider.currentLabels((0..<30).map { "g\($0)" }).isEmpty)
        #expect(server.requests.filter { $0.url.path == "/v1.0/me/mailFolders" }.count == 1)
    }

    @Test func aFullListingNeedsNoSecondFetchAndSurvivesRefusals() async throws {
        server.add(.init(id: "o", folder: "f-inbox", header: "<o@example.com>", received: "2020-01-01T00:00:00Z"))
        server.failures = [("f-inbox/messages/delta", HTTPResponse(status: 400))]
        try await sync()
        #expect(try store.message(me, "o") != nil)
        server.requests = []
        _ = try await provider.list(.all, pageToken: nil, pageSize: 10)
        let sent = server.requests.count
        #expect(try await provider.messages(["o"], includeBody: false).map(\.id) == ["o"])
        #expect(server.requests.count == sent)
        server.failures = [("fileAttachment", HTTPResponse(status: 400))]
        server.mails["o"]!.attachments = [["id": "p1", "name": "a.png", "isInline": false]]
        #expect(try await provider.messages(["o"], includeBody: true).first?.attachments.count == 1)
        server.failures = [("$deltatoken", HTTPResponse(status: 403, body: Data("SyncStateNotFound".utf8)))]
        await #expect(throws: ProviderError.historyExpired) {
            _ = try await provider.changes(since: try #require(store.syncState(me).historyID))
        }
    }

    @Test func searchSendsKQLAndFiltersTheRest() async throws {
        seed()
        let query = SearchQuery("from:ola faktura -subject:spam has:attachment is:unread")
        #expect(query.kql(me: me) == "(from:ola) AND (faktura) AND NOT (subject:spam) AND (hasAttachments:true)")
        #expect(try await provider.search(query, limit: 10) == ["a"])
        #expect(server.requests.last!.url.query!.contains("$search=%22%28from%3Aola%29"))
        #expect(try await provider.search(SearchQuery("in:trash"), limit: 10) == ["d"])
        #expect(try await provider.search(SearchQuery("label:projekty-alfa"), limit: 10) == ["c"])
    }
}

struct MicrosoftAuthTests {
    private final class Login: HTTPTransport, @unchecked Sendable {
        var status = 200
        var token = #"{"access_token":"at","refresh_token":"rt","expires_in":3600,"scope":"User.Read Mail.ReadWrite https://graph.microsoft.com/Mail.Send"}"#
        var requests: [HTTPRequest] = []
        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            requests.append(request)
            if request.url.host == "graph.microsoft.com" {
                return HTTPResponse(status: 200, body: Data(#"{"mail":null,"userPrincipalName":"Ola@Example.com"}"#.utf8))
            }
            return HTTPResponse(status: status, body: Data(token.utf8))
        }
    }

    @Test func theConfigNeedsNoGoogleFields() {
        let config = MicrosoftConfig.read(Data(#"{"microsoft":{"client_id":"abc"}}"#.utf8))
        #expect(config == MicrosoftConfig(clientID: "abc", tenant: "common"))
        #expect(MicrosoftConfig.read(Data(#"{"client_id":"g","client_secret":"s"}"#.utf8)) == nil)
        #expect(MicrosoftConfig.read(Data(#"{"microsoft":{"client_id":"a","tenant":"x/y?"}}"#.utf8)) == nil)
    }

    @Test func signingInUsesPKCEAndNoSecret() async throws {
        let transport = Login()
        let oauth = MicrosoftOAuth(config: .init(clientID: "abc", tenant: "contoso.example"), transport: transport)
        let attempt = oauth.authorizationRequest(port: 5000)
        let text = attempt.url.absoluteString
        #expect(text.hasPrefix("https://login.microsoftonline.com/contoso.example/oauth2/v2.0/authorize?"))
        #expect(text.contains("redirect_uri=http%3A%2F%2Flocalhost%3A5000%2Fcallback"))
        #expect(text.contains("code_challenge_method=S256") && text.contains("offline_access"))
        #expect(!text.contains("prompt=consent"))
        let grant = try await oauth.grant(redirect: ["state": attempt.state, "code": "c"], for: attempt)
        let form = String(decoding: transport.requests[0].body!, as: UTF8.self)
        #expect(form.contains("code_verifier=") && !form.contains("client_secret"))

        let store = try MailStore(), tokens = MemoryTokenStore()
        #expect(try oauth.addAccount(grant, store: store, tokens: tokens) == "ola@example.com")
        let account = try #require(try store.accounts().first)
        #expect(account.kind == .microsoft && account.server.clientID == "abc" && account.server.tenant == "contoso.example")
        #expect(tokens.refreshToken("ola@example.com") == "rt")

        try store.addAccount(id: "x@example.com", email: "x@example.com")
        tokens.save("google", for: "x@example.com")
        #expect(throws: ProviderError.self) {
            try oauth.addAccount(.init(email: "x@example.com", refreshToken: "ms"), store: store, tokens: tokens)
        }
        #expect(tokens.refreshToken("x@example.com") == "google")
    }

    @Test func refusalsAreToldApart() async throws {
        let transport = Login()
        let oauth = MicrosoftOAuth(config: .init(clientID: "abc"), transport: transport)
        let attempt = oauth.authorizationRequest(port: 1)
        await #expect(throws: MicrosoftSignInError.adminConsentRequired) {
            _ = try await oauth.exchange(redirect: ["state": attempt.state, "error": "access_denied",
                                                    "error_description": "AADSTS90094: admin"], for: attempt)
        }
        await #expect(throws: AuthError.stateMismatch) { _ = try await oauth.exchange(redirect: [:], for: attempt) }
        transport.status = 400
        transport.token = #"{"error":"invalid_grant"}"#
        await #expect(throws: AuthError.reauthorizationRequired) { _ = try await oauth.refresh("r") }
        transport.status = 200
        transport.token = #"{"access_token":"a","expires_in":1,"scope":"Mail.Read"}"#
        await #expect(throws: AuthError.missingScope) { _ = try await oauth.refresh("r") }
    }

    @Test func theRotatedRefreshTokenIsKept() async throws {
        let store = MemoryTokenStore()
        store.save("old", for: "me")
        let tokens = MicrosoftTokens(accountID: "me",
                                     oauth: MicrosoftOAuth(config: .init(clientID: "abc"), transport: Login()), store: store)
        #expect(try await tokens.accessToken() == "at")
        #expect(store.refreshToken("me") == "rt")
    }
}
