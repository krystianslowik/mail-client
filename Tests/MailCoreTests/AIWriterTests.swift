import Foundation
import Testing
@testable import MailCore

private final class Writer: HTTPTransport, @unchecked Sendable {
    var requests: [[String: Any]] = []
    var reply = ("end_turn", "Cześć")

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.append(try JSONSerialization.jsonObject(with: request.body!) as! [String: Any])
        let body: [String: Any] = ["stop_reason": reply.0, "content": [["type": "text", "text": reply.1]],
                                   "usage": ["input_tokens": 1000, "output_tokens": 100]]
        return HTTPResponse(status: 200, body: try JSONSerialization.data(withJSONObject: body))
    }
}

struct AIWriterTests {
    private func setup(ai: Bool) throws -> (MailStore, Writer, AIRunner) {
        let store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
        var account = try store.accounts()[0]
        account.ai = ai
        try store.updateAccount(account)
        for number in 1...3 {
            try store.save("me", Message(id: "\(number)", threadID: "t", date: Date(timeIntervalSince1970: Double(number)),
                                         subject: "s", snippet: "", labelIDs: ["INBOX"], participants: [:],
                                         bodyText: String(repeating: "x", count: 30_000), bodyHTML: nil, attachments: []))
        }
        let writer = Writer()
        let runner = AIRunner(rules: RuleRunner(store: store) { _, _, _ in throw AIError.busy },
                              client: AIClient(transport: writer, apiKey: "k"))
        return (store, writer, runner)
    }

    @Test func aSummaryCostsAndIsCutToSize() async throws {
        let (store, writer, runner) = try setup(ai: true)
        #expect(try await runner.write(.summary, thread: ThreadKey("me", "t"), accountID: "me", language: "Polski") == "Cześć")
        #expect(try store.aiSpent() == 0.006)
        let content = (writer.requests[0]["messages"] as! [[String: Any]])[0]["content"] as! String
        #expect(content.count < 40_000 && content.contains(#""older_left_out":0"#))
        #expect(writer.requests[0]["model"] as? String == "claude-opus-5-6")
    }

    @Test func aClosedAccountIsNeverSent() async throws {
        let (_, writer, runner) = try setup(ai: false)
        await #expect(throws: AIRunner.Stop.closed) {
            try await runner.write(.summary, thread: ThreadKey("me", "t"), accountID: "me", language: "English")
        }
        #expect(writer.requests.isEmpty)
    }

    @Test func aCutAnswerIsNoAnswer() async throws {
        let (store, writer, runner) = try setup(ai: true)
        writer.reply = ("max_tokens", "Cze")
        await #expect(throws: AIError.request("max_tokens")) {
            try await runner.write(.draft(wish: ""), thread: nil, accountID: "me", language: "English")
        }
        #expect(try store.aiSpent() > 0)
    }

    @Test func oldSettingsStillLoad() throws {
        let old = #"{"model":"claude-sonnet-5-6","effort":"high","monthlyLimit":5}"#
        let settings = try JSONDecoder().decode(AISettings.self, from: Data(old.utf8))
        #expect(settings.model == "claude-sonnet-5-6" && settings.monthlyLimit == 5 && settings.writeModel == "claude-opus-5-6")
    }
}
