import Foundation

/// The message was handed over and no answer came: it may or may not have gone out.
public struct SMTPUnconfirmed: Error, Equatable {}

/// Submits one message over TLS. Errors say whether anything can have gone out:
/// `.notSent` nothing did, `.badRequest` the server refused it for good, `SMTPUnconfirmed` unknown.
struct SMTPClient {
    private var reader: MailReader
    private let stream: any MailStream
    private var extensions: [String: String] = [:]

    private struct Reply {
        var code: Int
        var lines: [String]
        var text: String { IMAPParser.clean(lines.joined(separator: " ")) }
    }

    private init(_ stream: any MailStream) {
        self.stream = stream
        reader = MailReader(stream)
    }

    private mutating func reply() async throws -> Reply {
        var lines: [String] = []
        while true {
            let line = try await reader.line(limit: 4096)
            guard line.count >= 3, let code = Int(String(decoding: line.prefix(3), as: UTF8.self)),
                  (200..<600).contains(code), lines.count < 200 else {
                throw MailWireError.protocolError("not an SMTP reply")
            }
            lines.append(String(decoding: line.dropFirst(4), as: UTF8.self))
            if line.count == 3 || line[3] != UInt8(ascii: "-") { return Reply(code: code, lines: lines) }
        }
    }

    /// `line` never carries a line break: every value in it was checked.
    private mutating func say(_ line: String) async throws -> Reply {
        guard !line.utf8.contains(where: { $0 == 13 || $0 == 10 || $0 == 0 }) else {
            throw ProviderError.badRequest("line break in an SMTP command")
        }
        try await stream.send(Array((line + "\r\n").utf8))
        return try await reply()
    }

    private mutating func hello() async throws {
        let answer = try await say("EHLO [127.0.0.1]")
        guard answer.code == 250 else { throw ProviderError.notSent("EHLO: \(answer.text)") }
        extensions = [:]
        for line in answer.lines.dropFirst() {
            let parts = line.split(separator: " ", maxSplits: 1)
            if let name = parts.first { extensions[name.uppercased()] = parts.count > 1 ? parts[1].uppercased() : "" }
        }
    }

    /// Connects, secures and authenticates.
    private static func open(_ endpoint: ServerSettings.Endpoint, password: String, dial: MailDial)
        async throws -> SMTPClient {
        var client = SMTPClient(try await dial(endpoint))
        do {
            try await client.login(endpoint, password: password)
        } catch {
            client.stream.close()
            throw error
        }
        return client
    }

    private mutating func login(_ endpoint: ServerSettings.Endpoint, password: String) async throws {
        let greeting = try await reply()
        guard greeting.code == 220 else { throw ProviderError.notSent("greeting: \(greeting.text)") }
        try await hello()
        if endpoint.security == .startTLS {
            guard extensions["STARTTLS"] != nil else { throw MailWireError.tls("the server does not offer STARTTLS") }
            let answer = try await say("STARTTLS")
            guard answer.code == 220 else { throw MailWireError.tls(answer.text) }
            guard reader.isEmpty else { throw MailWireError.tls("unexpected data before TLS") }
            try await stream.startTLS()
            try await hello()
        }
        let methods = Set((extensions["AUTH"] ?? "").split(separator: " ").map(String.init))
        var answer: Reply
        if methods.contains("PLAIN") || !methods.contains("LOGIN") {
            let secret = Data("\u{0}\(endpoint.username)\u{0}\(password)".utf8).base64EncodedString()
            answer = try await say("AUTH PLAIN \(secret)")
        } else {
            answer = try await say("AUTH LOGIN")
            if answer.code == 334 { answer = try await say(Data(endpoint.username.utf8).base64EncodedString()) }
            if answer.code == 334 { answer = try await say(Data(password.utf8).base64EncodedString()) }
        }
        if answer.code == 535 || answer.code == 534 { throw AuthError.reauthorizationRequired }
        guard answer.code == 235 else { throw ProviderError.notSent("sign-in: \(answer.text)") }
    }

    /// Checks that the server takes the password.
    static func check(_ endpoint: ServerSettings.Endpoint, password: String, dial: MailDial) async throws {
        var client = try await open(endpoint, password: password, dial: dial)
        _ = try? await client.say("QUIT")
        client.stream.close()
    }

    private static func address(_ email: String) throws -> String {
        guard Address(email: email).isValid, email.utf8.count < 255, !email.contains("\\") else {
            throw ProviderError.badRequest("not an address: \(IMAPParser.clean(email))")
        }
        return email
    }

    /// CRLF line ends only, and a dot at the start of a line doubled.
    static func dotStuffed(_ data: Data) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(data.count + data.count / 40 + 8)
        var atStart = true, previous: UInt8 = 0
        for byte in data {
            if byte == 10 && previous == 13 { previous = byte; continue }
            previous = byte
            if byte == 13 || byte == 10 {
                out += [13, 10]
                atStart = true
                continue
            }
            if atStart && byte == UInt8(ascii: ".") { out.append(byte) }
            atStart = false
            out.append(byte)
        }
        if !atStart { out += [13, 10] }
        return out
    }

    static func submit(_ message: Data, from: String, to recipients: [String], endpoint: ServerSettings.Endpoint,
                       password: String, dial: MailDial) async throws {
        let sender = try address(from)
        let recipients = try recipients.map(address)
        guard !recipients.isEmpty else { throw ProviderError.badRequest("no recipients") }
        var client: SMTPClient
        // Until the text goes out, every failure means nothing was sent.
        do {
            client = try await open(endpoint, password: password, dial: dial)
        } catch let error as ProviderError {
            throw error
        } catch is AuthError {
            throw ProviderError.notSent("the server refused the password")
        } catch {
            throw ProviderError.notSent("\(error)")
        }
        defer { client.stream.close() }

        func refused(_ step: String, _ reply: Reply) -> ProviderError {
            reply.code >= 500 ? .badRequest("\(step): \(reply.text)") : .notSent("\(step): \(reply.text)")
        }
        do {
            var option = ""
            if !(sender + recipients.joined()).allSatisfy(\.isASCII) {
                guard client.extensions["SMTPUTF8"] != nil else {
                    throw ProviderError.badRequest("the server does not take addresses with such letters")
                }
                option = " SMTPUTF8"
            }
            var answer = try await client.say("MAIL FROM:<\(sender)>\(option)")
            guard answer.code == 250 else { throw refused("sender", answer) }
            // One refused recipient stops the whole message: half a delivery cannot be repaired.
            for recipient in recipients {
                answer = try await client.say("RCPT TO:<\(recipient)>")
                guard answer.code == 250 || answer.code == 251 else { throw refused(recipient, answer) }
            }
            answer = try await client.say("DATA")
            guard answer.code == 354 else { throw refused("DATA", answer) }
        } catch let error as ProviderError {
            throw error
        } catch {
            throw ProviderError.notSent("\(error)")
        }
        let final: Reply
        do {
            try await client.stream.send(dotStuffed(message) + Array(".\r\n".utf8))
            final = try await client.reply()
        } catch {
            throw SMTPUnconfirmed()
        }
        guard final.code == 250 else {
            // An answer of 4xx or 5xx says the server did not take it.
            if final.code >= 400 { throw refused("message", final) }
            throw SMTPUnconfirmed()
        }
        _ = try? await client.say("QUIT")
    }
}
