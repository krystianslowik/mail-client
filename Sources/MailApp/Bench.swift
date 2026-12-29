import AppKit
import MailCore
import MailUI

/// Memory and response times of the running app on a large synthetic mailbox:
/// `mail-client --bench <directory>`. Prints one "bench" line per measurement.
@MainActor
enum Bench {
    static func run(directory: String) async throws {
        MotionSettings.instant = true
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let path = directory + "/bench.sqlite"
        try seed(MailStore(path: path))
        report("memory after seeding, before the window")

        // A connection that has read nothing yet; the system still holds the file from the seeding.
        do {
            let cold = try MailStore(path: path)
            let asked = ContinuousClock.now
            _ = try cold.threads(.inbox, limit: 50)
            print("bench first list query, new connection \(milliseconds(since: asked)) ms")
        }

        let start = ContinuousClock.now
        let model = MailModel(store: try MailStore(path: path))
        let controller = AppController(model: model, demo: true)
        controller.window.setContentSize(NSSize(width: 1280, height: 800))
        controller.window.orderFrontRegardless()
        model.reload()
        draw(controller)
        print("bench open window \(milliseconds(since: start)) ms")
        try await settle("memory with the window open")

        func time(_ name: String, _ count: Int, _ work: () -> Void) {
            var worst = 0.0, total = 0.0, slowest = ""
            for index in 0..<count {
                let start = ContinuousClock.now
                autoreleasepool {
                    work()
                    draw(controller)
                }
                let spent = milliseconds(since: start)
                if spent > worst {
                    worst = spent
                    slowest = "#\(index) on \(model.cursor?.threadID ?? "-")"
                }
                total += spent
            }
            print("bench \(name): mean \((total / Double(count) * 10).rounded() / 10) ms, worst \(worst) ms (\(slowest))")
        }
        time("next thread (J)", 40) { model.move(1) }
        for _ in 0..<10 { model.showMore() }
        time("next thread (J), 550 rows loaded", 40) { model.move(1) }
        time("archive (E)", 20) { model.archive() }
        time("switch account", 9) { model.select(account: ["a", "b", nil][Int.random(in: 0..<3)]) }
        model.select(account: nil)
        try await settle("memory after triage")
        reportWebKit("before any HTML mail")

        model.open(ThreadKey("a", "long"), byUser: false)
        draw(controller)
        try await settle("memory with a 100 message thread")
        // The HTML newsletter alone: what the model does, then what the pane does with it.
        let render = model.onChange
        model.onChange = {}
        var opened = ContinuousClock.now
        model.open(ThreadKey("a", "news"), byUser: false)
        print("bench open news, model \(milliseconds(since: opened)) ms")
        opened = ContinuousClock.now
        controller.root.pane.update()
        draw(controller)
        print("bench open news, pane and draw \(milliseconds(since: opened)) ms")
        // The same opening without the long thread to take down, and a text mail after it, tell
        // what of that time is the newsletter's.
        for (name, id) in [("short text thread", "t4999"), ("news after a short thread", "news"),
                           ("long thread", "long"), ("text thread after the long one", "t4998")] {
            model.open(ThreadKey("a", id), byUser: false)
            opened = ContinuousClock.now
            controller.root.pane.update()
            draw(controller)
            print("bench pane: \(name) \(milliseconds(since: opened)) ms")
        }
        model.open(ThreadKey("a", "news"), byUser: false)
        model.onChange = render
        render()
        draw(controller)
        try await settle("memory with an HTML mail (WebKit processes not included)")
        reportWebKit("with an HTML mail")
        model.open(ThreadKey("a", "long"), byUser: false)
        draw(controller)
        try await Task.sleep(for: .seconds(8))
        reportWebKit("10 s after leaving it")
        // Their own label, so triage above cannot archive them away.
        model.go(to: .named("listy"))
        model.open(ThreadKey("a", "letters"), byUser: false)
        print("bench letters thread: \(model.current == nil ? "NOT OPENED" : "opened, \(model.threadItems.count) items")")
        draw(controller)
        try await settle("memory with 10 unread HTML messages in one thread")
        reportWebKit("with 10 unread HTML messages")
        // Upwards: the letters are the oldest thread here, so there is nothing below them.
        time("next HTML thread (J), main thread", 15) { model.move(-1) }
        model.go(to: .inbox)
        model.open(ThreadKey("a", "long"), byUser: false)
        draw(controller)
        time("show 50 more", 10) { model.showMore() }
        try await settle("memory with 550 rows in the list")
        time("database alone, 550 rows", 10) { _ = try? model.store.threads(.inbox, limit: 550) }
        // The long thread is the open one and the first to go, so it is said apart from the rest.
        archivePhases("100 message thread", 1, controller)
        time("archive (E), 550 rows loaded", 10) { model.archive() }
        archivePhases("550 rows loaded", 10, controller)
    }

    /// Archive taken apart: the same steps as the key, one at a time, means over `count`.
    private static func archivePhases(_ name: String, _ count: Int, _ controller: AppController) {
        let model = controller.model, root = controller.root
        var spent: [(phase: String, total: Double)] = []
        func measure(_ index: Int, _ phase: String, _ work: () -> Void) {
            let start = ContinuousClock.now
            work()
            let time = milliseconds(since: start)
            if index == 0 { spent.append((phase, time)) }
            else if let at = spent.firstIndex(where: { $0.phase == phase }) { spent[at].total += time }
        }
        for index in 0..<count {
            guard let key = model.cursor else { return }
            let render = model.onChange
            measure(index, "database write") { _ = try? MailActions(store: model.store).archive([key]) }
            // The first reads after the write, one by one: the reload below would otherwise pay for them unseen.
            measure(index, "push failures") { _ = try? model.store.takePushFailures() }
            measure(index, "first list query after the write") { _ = try? model.store.threads(.inbox, limit: 550) }
            // Reads the list and the counts and loads the next thread, without showing any of it.
            model.onChange = {}
            measure(index, "reload") { model.reload() }
            // Says whether the cost above is only that of the first read after a write.
            measure(index, "reload again") { model.reload() }
            model.onChange = render
            // Both are part of the reload above, run again to show their share.
            measure(index, "(of it counts)") {
                _ = try? model.store.unreadCountsByLabel()
                _ = try? model.store.unreadThreadCount()
                _ = try? model.store.unreadCountsBySplit()
            }
            measure(index, "(of it list query)") { _ = try? model.store.threads(.inbox, limit: 550) }
            measure(index, "list diff and draw") {
                root.list.update()
                draw(controller)
            }
            measure(index, "next thread open and draw") {
                root.pane.update()
                draw(controller)
            }
            measure(index, "rest of the window") {
                render()
                draw(controller)
            }
        }
        for part in spent {
            print("bench archive, \(name), \(part.phase): \((part.total / Double(count) * 10).rounded() / 10) ms")
        }
    }

    private static func draw(_ controller: AppController) {
        controller.root.layoutSubtreeIfNeeded()
        controller.window.displayIfNeeded()
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let spent = (ContinuousClock.now - start).components
        return (Double(spent.seconds) * 10_000 + Double(spent.attoseconds) / 1e14).rounded() / 10
    }

    private static func settle(_ name: String) async throws {
        try await Task.sleep(for: .seconds(2))
        report(name)
    }

    /// WebKit renders in processes of its own. Resident size counts shared pages too, so it overstates.
    private static func reportWebKit(_ name: String) {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axo", "rss=,comm="]
        let pipe = Pipe()
        ps.standardOutput = pipe
        guard (try? ps.run()) != nil else { return }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let found = output.split(separator: "\n").filter { $0.contains("com.apple.WebKit") }.map { line -> String in
            let kilobytes = Int(line.split(separator: " ").first ?? "") ?? 0
            return "\(line.split(separator: ".").last ?? "?") \(kilobytes / 1024) MB"
        }
        print("bench WebKit \(name): \(found.isEmpty ? "no processes" : found.joined(separator: ", "))")
    }

    /// The figure Activity Monitor shows.
    private static func report(_ name: String) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        if result == KERN_SUCCESS { print("bench \(name): \(info.phys_footprint / 1_048_576) MB") }
    }

    /// 3 accounts with 10 000 messages each, a long thread and an HTML mail.
    private static func seed(_ store: MailStore) throws {
        let now = Date()
        let body = String(repeating: "Zdanie testowe bez znaczenia, powtarzane dla objętości. ", count: 60)
        for account in ["a", "b", "c"] {
            try store.addAccount(id: account, email: "\(account)@example.com")
            try store.saveLabels(account, (1...20).map {
                MailLabel(id: "L\($0)", name: "temat-\($0)", isSystem: false, kind: .label)
            } + [MailLabel(id: "H", name: "listy", isSystem: false, kind: .label)])
            var messages = (0..<10_000).map { number in
                Message(id: "m\(number)", threadID: "t\(number / 2)", date: now.addingTimeInterval(Double(number - 20_000)),
                        subject: "Temat numer \(number)", snippet: "Skrót wiadomości \(number)",
                        labelIDs: number % 15 == 0 ? ["INBOX", "UNREAD", "L\(1 + number % 20)"] : ["INBOX", "L\(1 + number % 20)"],
                        participants: [.from: [Address(name: "Osoba \(number % 200)", email: "p\(number % 200)@example.com")]],
                        bodyText: body)
            }
            if account == "a" {
                messages += (0..<100).map { number in
                    Message(id: "long\(number)", threadID: "long", date: now.addingTimeInterval(Double(number - 200)),
                            subject: "Długi wątek", snippet: "Odpowiedź \(number)", labelIDs: ["INBOX"],
                            participants: [.from: [Address(name: "Osoba", email: "p@example.com")]], bodyText: body)
                }
                let rows = String(repeating: "<tr><td style=\"padding:8px\">\(body)</td></tr>", count: 30)
                messages.append(Message(id: "news", threadID: "news", date: now.addingTimeInterval(-10_005), subject: "Newsletter", snippet: "n",
                                        labelIDs: ["INBOX"], bodyHTML: "<table width=\"640\">\(rows)</table>"))
            }
            if account == "a" {
                let html = "<table width=\"600\"><tr><td>\(String(repeating: "<p>\(body)</p>", count: 4))</td></tr></table>"
                // 20 single HTML threads and one thread of 10 unread HTML messages, near the top.
                messages += (0..<20).map { number in
                    Message(id: "h\(number)", threadID: "h\(number)", date: now.addingTimeInterval(Double(-10_010 - number)),
                            subject: "HTML \(number)", snippet: "n", labelIDs: ["H"], bodyHTML: html)
                }
                messages += (0..<10).map { number in
                    Message(id: "letter\(number)", threadID: "letters", date: now.addingTimeInterval(Double(-10_040 - number)),
                            subject: "Listy", snippet: "n", labelIDs: ["H", "UNREAD"], bodyHTML: html)
                }
            }
            let sync = try store.beginFullSync(account, startHistoryID: "1")
            try store.savePage(account, messages: messages, generation: sync.generation,
                               nextPhase: .all, nextPageToken: nil)
        }
    }
}
