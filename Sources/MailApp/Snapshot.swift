import AppKit
import MailCore
import MailUI

/// Renders fixed scenarios of the demo mailbox to PNG, so the UI can be checked from CI.
@MainActor
enum Snapshot {
    struct Scenario {
        var name: String
        var dark = false
        var size = NSSize(width: 1280, height: 800)
        var setup: (MailModel) -> Void = { _ in }
        /// Applied after the content has loaded.
        var resize: NSSize?
        var language = Language.en
        /// Shows the popover's content in the corner: a popover is a window of its own and is not captured.
        var why = false
        /// Shows the IMAP form over the window: in the app it is a sheet, a window of its own.
        var imap: IMAPForm?
    }

    private static func imapForm() -> IMAPForm {
        var form = IMAPForm()
        form.email = "ola@example.com"
        form.password = "synthetic"
        return form
    }

    /// The second step, with a server that marks no folder.
    private static func imapFolders() -> IMAPForm {
        var form = imapForm()
        let folders = [("Sent", "Wysłane"), ("Kosz", "Kosz"), ("Szkice", "Szkice")]
        form.accept(IMAPSetup.Found(folders: folders.map { IMAPSetup.Folder(id: $0.0, name: $0.1) },
                                    suggested: [.sent: "Sent", .drafts: "Szkice", .trash: "Kosz"]))
        return form
    }

    static let scenarios: [Scenario] = [
        Scenario(name: "main"),
        Scenario(name: "main-dark", dark: true),
        Scenario(name: "long-thread") { $0.open(ThreadKey("praca", "t4"), byUser: false) },
        Scenario(name: "newsletter") { $0.open(ThreadKey("prywatne", "t6"), byUser: false) },
        Scenario(name: "newsletter-small", size: NSSize(width: 760, height: 520)) {
            $0.open(ThreadKey("prywatne", "t6"), byUser: false)
        },
        Scenario(name: "newsletter-resized", setup: { $0.open(ThreadKey("prywatne", "t6"), byUser: false) },
                 resize: NSSize(width: 760, height: 520)),
        Scenario(name: "search") { $0.startSearch("zielinska") },
        Scenario(name: "folders", dark: true) { $0.show(.folders) },
        Scenario(name: "commands") { $0.show(.commands) },
        Scenario(name: "multi") { $0.toggleMark(); $0.move(1); $0.toggleMark() },
        Scenario(name: "archived") { $0.archive() },
        Scenario(name: "small", size: NSSize(width: 760, height: 520)),
        Scenario(name: "account") { $0.select(account: "praca") },
        Scenario(name: "account-dark", dark: true) { $0.select(account: "prywatne") },
        Scenario(name: "folder") { $0.go(to: .named("Umowy")) },
        Scenario(name: "drawer", size: NSSize(width: 760, height: 520)) { $0.toggleSidebar() },
        Scenario(name: "width-900", size: NSSize(width: 900, height: 800)),
        Scenario(name: "width-1040", size: NSSize(width: 1040, height: 800)),
        Scenario(name: "width-1600", size: NSSize(width: 1600, height: 800)),
        Scenario(name: "signed-out") {
            try? $0.store.setNeedsLogin("prywatne", true)
            $0.reload()
        },
        Scenario(name: "compose") { model in
            model.compose()
            model.edit(.to, "Marta Zielińska <marta@example.com>")
            model.edit(.subject, "Umowa, wersja 3")
            model.edit(.body, "Cześć Marta,\n\nw załączniku wersja z 60 dniami wypowiedzenia.\n\nPozdrawiam")
            model.attach(filename: "umowa-v3.pdf", mimeType: "application/pdf", data: Data(count: 180_000))
        },
        Scenario(name: "compose-recipients") { model in
            model.compose()
            model.edit(.to, "Marta Zielińska <marta@example.com>, \"Kowalski-Nowakowski, Aleksander\" <aleksander.kowalski@example.com>, ola@example.com")
            model.edit(.cc, "Tomek <tomek@example.com>")
            model.reload()
        },
        Scenario(name: "compose-small", size: NSSize(width: 760, height: 520)) { model in
            model.compose()
            model.send()
        },
        Scenario(name: "reply", dark: true) { model in
            model.open(ThreadKey("praca", "t1"), byUser: false)
            model.reply()
            model.edit(.body, "Cześć Marta,\n\n30 dni to za mało, proponuję 60.")
            model.reload() // typing does not repaint; here nobody typed
        },
        Scenario(name: "reply-small", size: NSSize(width: 760, height: 520)) { model in
            model.open(ThreadKey("praca", "t1"), byUser: false)
            model.replyAll()
        },
        Scenario(name: "sending") { model in
            model.compose()
            model.edit(.to, "marta@example.com")
            model.send()
        },
        Scenario(name: "snippet-list") { model in
            DemoMail.snippets(model)
            model.compose()
            model.edit(.to, "Marta Zielińska <marta@example.com>")
            model.edit(.body, "Hi,\n\n;l")
            model.reload()
            model.bodyTyped(NSRange(location: 7, length: 0))
            model.reload()
        },
        Scenario(name: "snippet-picker", dark: true) { model in
            DemoMail.snippets(model)
            model.compose()
            model.handle(.character("k"), command: true, typing: true)
        },
        Scenario(name: "snippet-blanks") { model in
            DemoMail.snippets(model)
            model.compose()
            model.edit(.to, "marta@example.com")
            if let snippet = model.snippets.first { model.insert(snippet) }
            model.send()
        },
        Scenario(name: "pl-missing-attachment", setup: { model in
            model.compose()
            model.edit(.to, "marta@example.com")
            model.edit(.body, "Cześć Marta,\n\nprzesyłam umowę w załączniku.")
            model.reload()
            model.send()
        }, language: .pl),
        Scenario(name: "settings-snippets") { model in
            DemoMail.snippets(model)
            model.showSettings(.snippets)
        },
        Scenario(name: "splits") { DemoMail.splits($0) },
        Scenario(name: "splits-editor") { model in
            DemoMail.splits(model)
            model.showSplits()
        },
        Scenario(name: "rules", dark: true) { model in
            DemoMail.rules(model)
            model.showRules()
        },
        Scenario(name: "rules-trial") { model in
            DemoMail.rules(model)
            model.showRules()
            model.tryRule()
        },
        Scenario(name: "rules-small", size: NSSize(width: 760, height: 520)) { model in
            model.showRules()
            model.newRule()
            model.saveEditor()
        },
        Scenario(name: "why", setup: { DemoMail.why($0) }, why: true),
        Scenario(name: "review") { DemoMail.review($0) },
        Scenario(name: "habit") { DemoMail.habit($0) },
        Scenario(name: "pl-habit-small", size: NSSize(width: 760, height: 520), setup: { DemoMail.habit($0) },
                 language: .pl),
        Scenario(name: "rules-ai") { model in
            DemoMail.review(model)
            model.showRules("hiring")
        },
        Scenario(name: "rules-ai-list", dark: true) { model in
            DemoMail.review(model)
            model.showRules("hiring")
            model.updateRule {
                $0.conditions = [Condition(.ai, "Którego klienta to dotyczy?", options: ["Norwid", "Borealis"])]
                $0.actions = [RuleAction(.addLabel, "engagements-fde/{ai}")]
            }
        },
        Scenario(name: "snooze") { model in
            model.showSnooze()
        },
        Scenario(name: "send-later") { model in
            model.compose()
            model.edit(.to, "marta@example.com")
            model.edit(.subject, "Umowa")
            model.edit(.body, "Cześć Marta,")
            model.showSendLater()
        },
        Scenario(name: "scheduled") { model in
            model.compose()
            model.edit(.to, "marta@example.com")
            model.edit(.subject, "Umowa")
            model.edit(.body, "Cześć Marta,\n\n30 dni to za mało, proponuję 60.")
            model.showSendLater()
            model.choose(0)
            model.go(to: .scheduled)
        },
        Scenario(name: "remind-picker") { model in
            model.showFollowUp()
        },
        Scenario(name: "pl-remind-composer", size: NSSize(width: 760, height: 520), setup: { model in
            model.setKey(true)
            for var account in model.accounts {
                account.ai = true
                try? model.store.updateAccount(account)
            }
            model.reload()
            model.compose()
            model.edit(.to, "marta@example.com, jan@example.com")
            model.edit(.subject, "Umowa")
            model.edit(.body, "Cześć,")
            model.showFollowUp()
            model.choose(2)
        }, language: .pl),
        Scenario(name: "no-reply") { model in
            guard let thread = model.current else { return }
            _ = try? model.store.setFollowUp(thread.key, .workingDays(2), now: Date())
            _ = try? model.store.checkFollowUps(thread.accountID, now: Date().addingTimeInterval(14 * 86_400))
            model.reload()
        },
        Scenario(name: "pl-waiting", setup: { model in
            guard let thread = model.current else { return }
            _ = try? model.store.setFollowUp(thread.key, .workingDays(3), now: Date())
            model.reload()
            model.go(to: .followUps)
        }, language: .pl),
        Scenario(name: "loose-ends") { model in
            DemoMail.looseEnds(model)
            model.go(to: .looseEnds)
        },
        Scenario(name: "pl-loose-ends-dark", dark: true, setup: { model in
            DemoMail.looseEnds(model)
            model.go(to: .looseEnds)
        }, language: .pl),
        Scenario(name: "reply-ready") { model in
            DemoMail.looseEnds(model)
            let key = ThreadKey("projekt", "le-client")
            if let since = model.looseEnd(key)?.since {
                try? model.store.keepProposal(key, since: since, "Cześć Ewa,\n\ntak, podniesiemy limit na czas testów. Jakiej wartości potrzebujecie i do kiedy?")
            }
            model.reload()
            model.go(to: .looseEnds)
            model.open(key, byUser: false)
            model.openProposal()
        },
        Scenario(name: "loose-end-read") { model in
            DemoMail.looseEnds(model)
            if let since = model.looseEnd(ThreadKey("projekt", "le-client"))?.since {
                try? model.store.keepProposal(ThreadKey("projekt", "le-client"), since: since, "Cześć Ewa")
            }
            model.reload()
            model.go(to: .looseEnds)
            model.open(ThreadKey("projekt", "le-client"), byUser: false)
        },
        Scenario(name: "label-delete") { model in
            model.askDelete("Umowy")
        },
        Scenario(name: "label-rename", dark: true) { model in
            model.askRename("engagements-fde/Norwid")
        },
        Scenario(name: "many-accounts") { model in
            DemoMail.manyAccounts(model)
            model.select(account: "klient-27")
            model.compose()
        },
        Scenario(name: "many-accounts-sender", dark: true) { model in
            DemoMail.manyAccounts(model)
            model.compose()
            model.pickSender()
            model.setOverlayQuery("klient-2")
        },
        Scenario(name: "settings-tidy") { model in
            DemoMail.clutter(model)
            model.showSettings(.tidy)
        },
        Scenario(name: "company") { model in
            DemoMail.looseEnds(model)
            try? model.store.saveCompanyNote("borealis.example", "Ewa decyduje o budżecie. Dzwonić po 14.")
            model.setKey(true)
            for var account in model.accounts {
                account.ai = true
                try? model.store.updateAccount(account)
            }
            model.reload()
            model.go(to: .company("borealis.example"))
            // The demo has no runner.
            model.onEffect = { _ in }
            model.askBrief()
            model.briefed("borealis.example", "Testy w sandboxie trwają, blokuje je limit zapytań.\n\nPo naszej stronie\nPodniesienie limitu, od dziś.\nOdpowiedź w sprawie SSO, obiecana dwa dni temu.\n\nPo ich stronie\nLogi z wtorku, prośba sprzed ośmiu dni.")
        },
        Scenario(name: "summary") { model in
            model.setKey(true)
            for var account in model.accounts {
                account.ai = true
                try? model.store.updateAccount(account)
            }
            model.reload()
            // The demo has no runner, and its "no key" answer would take the card away.
            model.onEffect = { _ in }
            model.summarize()
            if let key = model.cursor {
                model.summarized(key, "Prawnicy chcą skrócić wypowiedzenie z 90 do 30 dni.\nPodpis w czwartek rano.\nMarta czeka na odpowiedź do środy.")
            }
        },
        Scenario(name: "ai-draft") { model in
            model.setKey(true)
            for var account in model.accounts {
                account.ai = true
                try? model.store.updateAccount(account)
            }
            model.reload()
            model.reply()
            model.showDraftWish()
        },
        Scenario(name: "settings-worker") { model in
            for var account in model.accounts where account.id == "praca" {
                account.worker = true
                try? model.store.updateAccount(account)
            }
            model.reload()
            model.setWorkerAddress("https://worker.example")
            model.hasWorkerSecret = true
            model.setWorker(.reachable(["praca@example.com"]))
            model.showSettings(.worker)
        },
        Scenario(name: "pl-snoozed", setup: { model in
            model.setKey(true)
            for var account in model.accounts {
                account.ai = true
                try? model.store.updateAccount(account)
            }
            model.reload()
            model.showSnooze()
            model.snooze(until: Date().addingTimeInterval(86_400))
            // Closed as after a choice, so the toolbar is in the picture and its clicks are checked.
            model.closeOverlay()
            model.go(to: .snoozed)
        }, language: .pl),
        Scenario(name: "settings-agent", size: NSSize(width: 1280, height: 1500)) { model in
            DemoMail.review(model)
            for var account in model.accounts where account.id != "prywatne" {
                account.agent = true
                try? model.store.updateAccount(account)
            }
            try? model.store.logAgent("get_thread", accountID: "praca", target: "t1")
            try? model.store.logAgent("create_draft", accountID: "praca", target: "d1")
            model.reload()
            model.setAgentServer(.listening)
            model.showSettings(.ai)
        },
        Scenario(name: "settings-ai") { model in
            DemoMail.review(model)
            model.showSettings(.ai)
        },
        Scenario(name: "bundles") { DemoMail.bundles($0) },
        Scenario(name: "bundles-open-dark", dark: true) { model in
            DemoMail.bundles(model)
            if let row = model.threads.first(where: { $0.key.isBundle }) { model.open(row.key) }
        },
        Scenario(name: "pl-bundles-small", size: NSSize(width: 760, height: 520),
                 setup: { DemoMail.bundles($0) }, language: .pl),
        Scenario(name: "bundle-offer") { DemoMail.bundles($0, bundle: false) },
        Scenario(name: "menu-thread") { model in
            if let key = model.threads.first?.key { model.showMenu(row: key) }
        },
        Scenario(name: "menu-selection-dark", dark: true) { model in
            for thread in model.threads.prefix(3) { model.toggleMark(thread.key) }
            if let key = model.threads.first?.key { model.showMenu(row: key) }
        },
        Scenario(name: "first-run") { model in
            for account in model.accounts { model.accountRemoved(account.id) }
        },
        Scenario(name: "first-run-failed", dark: true, size: NSSize(width: 760, height: 520)) { model in
            for account in model.accounts { model.accountRemoved(account.id) }
            model.setLogin(.failed("access_denied"))
        },
        Scenario(name: "imap", setup: { model in
            for account in model.accounts { model.accountRemoved(account.id) }
        }, imap: imapForm()),
        Scenario(name: "pl-imap-folders", dark: true, language: .pl, imap: imapFolders()),
        Scenario(name: "newsletter-text") {
            $0.reading = .text
            $0.open(ThreadKey("prywatne", "t6"), byUser: false)
        },
        Scenario(name: "written-dark", dark: true) { DemoMail.written($0) },
        Scenario(name: "invitation") { DemoMail.invitation($0) },
        Scenario(name: "invitation-dark", dark: true) { DemoMail.invitation($0) },
        Scenario(name: "invite-card") { DemoMail.invite($0) },
        Scenario(name: "invite-card-dark", dark: true) { DemoMail.invite($0) },
        Scenario(name: "invite-cancelled") { DemoMail.invite($0, cancelled: true) },
        Scenario(name: "pl-invite-cancelled-dark", dark: true, setup: { DemoMail.invite($0, cancelled: true) },
                 language: .pl),
        Scenario(name: "invite-updated") { DemoMail.changedInvites($0) },
        Scenario(name: "invite-accepted") { DemoMail.changedInvites($0, open: "accepted") },
        Scenario(name: "pl-invite-proposed-dark", dark: true,
                 setup: { DemoMail.changedInvites($0, open: "proposed") }, language: .pl),
        Scenario(name: "docs-notice") { DemoMail.docsNotice($0) },
        Scenario(name: "docs-notice-dark", dark: true) { DemoMail.docsNotice($0) },
        Scenario(name: "shortcuts") { $0.show(.shortcuts) },
        Scenario(name: "pl-shortcuts-small", size: NSSize(width: 760, height: 520), setup: { $0.show(.shortcuts) },
                 language: .pl),
        Scenario(name: "settings") { $0.showSettings() },
        Scenario(name: "settings-reading", dark: true) { $0.showSettings(.reading) },
        Scenario(name: "settings-accounts") { $0.showSettings(.accounts) },
        Scenario(name: "settings-labels") { $0.showSettings(.labels) },
        Scenario(name: "settings-writing", dark: true) { model in
            model.update(account: "praca") { $0.signature = "Pozdrawiam\nK." }
            model.showSettings(.writing)
        },
        Scenario(name: "settings-data") { $0.showSettings(.data) },
        Scenario(name: "settings-shortcuts") { $0.showSettings(.shortcuts) },
        Scenario(name: "settings-small", size: NSSize(width: 760, height: 520)) { $0.showSettings(.reading) },
        Scenario(name: "pl-settings", setup: { $0.showSettings(.reading) }, language: .pl),
        Scenario(name: "pl-main", language: .pl),
        Scenario(name: "pl-small", size: NSSize(width: 760, height: 520), language: .pl),
        Scenario(name: "pl-commands", setup: { $0.show(.commands) }, language: .pl),
        Scenario(name: "many-labels") { model in
            for number in 1...30 {
                for account in model.accounts {
                    try? model.store.addLabel(account.id, MailLabel(
                        id: "T\(number)", name: "temat-o-bardzo-dlugiej-nazwie-\(number)", isSystem: false, kind: .label))
                }
            }
            model.reload()
        },
    ]

    static func run(directory: String) async throws {
        MotionSettings.instant = true
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Calendar.current.date(bySettingHour: 10, minute: 40, second: 0, of: Date()) ?? Date()
        for scenario in scenarios {
            let model = MailModel(store: try DemoMail.store(now: now), now: { now })
            model.language = scenario.language
            let controller = AppController(model: model, demo: true)
            controller.window.appearance = NSAppearance(named: scenario.dark ? .darkAqua : .aqua)
            controller.window.setContentSize(scenario.size)
            controller.window.orderFrontRegardless()
            model.reload()
            controller.root.layoutSubtreeIfNeeded()
            scenario.setup(model)
            try await Task.sleep(for: .seconds(2))
            if let size = scenario.resize {
                controller.window.setContentSize(size)
                controller.root.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .seconds(2))
            }
            if scenario.why {
                let column = Why.column(model) {}
                let box = Canvas.drawing { Draw.box($0, radius: 10, fill: Theme.panel) }
                box.frame = NSRect(x: controller.root.bounds.width - 390, y: 60, width: 360, height: column.height(for: 360))
                column.frame = box.bounds
                box.addSubview(column)
                controller.root.addSubview(box)
            }
            if let form = scenario.imap {
                let view = IMAPFormView(form: form, text: model.text)
                let box = Canvas.drawing { Draw.box($0, radius: 10, fill: Theme.panel) }
                let size = view.fittingSize
                box.frame = NSRect(x: (controller.root.bounds.width - size.width) / 2, y: 40,
                                   width: size.width, height: size.height)
                view.frame = box.bounds
                box.addSubview(view)
                controller.root.addSubview(box)
            }
            controller.root.layoutSubtreeIfNeeded()
            try await png(of: controller, to: folder.appendingPathComponent("\(scenario.name).png"))
            // The form covers what is under it, which the click checks would report.
            if scenario.imap == nil { report(controller, scenario.name) }
            controller.window.orderOut(nil)
            print("snapshot \(scenario.name)")
        }
    }

    /// Geometry and click targets, which the pictures cannot show.
    private static func report(_ controller: AppController, _ name: String) {
        let root = controller.root
        func describe(_ view: NSView) -> String {
            let frame = view.convert(view.bounds, to: root)
            return "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
        }
        print("snapshot \(name) window-buttons \(controller.windowButtons.map(describe)) card \(describe(root.list.superview!)) list \(Int(root.list.frame.width))")
        guard controller.model.overlay == nil, let frameView = root.superview else { return }
        if controller.model.composer?.inline == false {
            check(root.newMessage.controls, in: frameView, name: name, describe: describe)
            return
        }
        for scroll in scrollViews(in: root) where scroll.scrollerStyle != .overlay {
            print("snapshot \(name) SCROLLER-FAIL legacy at \(describe(scroll))")
        }
        var controls: [NSView] = controller.windowButtons
        if !root.sidebar.isHidden {
            controls += root.sidebar.headerButtons + [root.sidebar.settingsButton].compactMap { $0 }
        }
        // Under the drawer the card is covered on purpose.
        if !controller.model.drawerOpen {
            if !root.list.isHidden { controls += root.list.headerControls }
            if !root.pane.isHidden { controls += root.pane.toolbarControls }
            if !root.pane.isHidden && !root.pane.composer.isHidden { controls += root.pane.composer.controls }
            if !root.settings.isHidden { controls += root.settings.headerControls }
            if !root.editor.isHidden { controls += root.editor.headerControls }
            if !root.firstRun.isHidden { controls += root.firstRun.controls }
            if !root.habit.isHidden { controls += root.habit.controls }
        }
        check(controls, in: frameView, name: name, describe: describe)
        // Last: it rebuilds the toolbar, which the checks above measure.
        if name == "main" { click(controller) }
    }

    private static func check(_ controls: [NSView], in frameView: NSView, name: String, describe: (NSView) -> String) {
        for control in controls where !control.isHidden {
            let centre = control.convert(NSPoint(x: control.bounds.midX, y: control.bounds.midY), to: nil)
            let hit = frameView.hitTest(centre)
            if hit == nil || !(hit === control || hit!.isDescendant(of: control)) {
                let title = control.accessibilityLabel() ?? "window button"
                print("snapshot \(name) HIT-FAIL \(title) at \(describe(control)) got \(hit.map { String(describing: type(of: $0)) } ?? "nil")")
            }
        }
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
    }

    /// Table rows are not controls, so a real click on the second one must move the cursor.
    private static func click(_ controller: AppController) {
        let table = controller.root.list.tableView
        let rect = table.rect(ofRow: 1)
        let point = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                               windowNumber: controller.window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return }
        let before = controller.model.cursor
        guard let frameView = controller.root.superview, let hit = frameView.hitTest(point) else { return }
        // A table that takes the hit tracks the mouse in its own loop, so the release must be waiting.
        if hit === table { NSApp.postEvent(up, atStart: false) }
        hit.mouseDown(with: down)
        if hit !== table { hit.mouseUp(with: up) }
        let result = controller.model.cursor != before ? "moves the cursor" : "CLICK-FAIL"
        print("snapshot main row click on \(type(of: hit)) \(result)")
    }

    private static func png(of controller: AppController, to url: URL) async throws {
        let root = controller.root
        guard let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
        root.cacheDisplay(in: root.bounds, to: bitmap)
        // cacheDisplay leaves web views blank; draw their own snapshots on top.
        for view in root.pane.htmlViews.values {
            guard let web = view.web, web.window != nil, !web.isHiddenOrHasHiddenAncestor, controller.model.overlay == nil else { continue }
            let image = try await web.takeSnapshot(configuration: nil)
            let frame = web.convert(web.bounds, to: root)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            image.draw(in: NSRect(x: frame.minX, y: root.bounds.height - frame.maxY,
                                  width: frame.width, height: frame.height))
            NSGraphicsContext.restoreGraphicsState()
        }
        // The window buttons belong to the frame view, not to the content.
        for button in controller.windowButtons where !button.isHidden {
            guard let picture = button.bitmapImageRepForCachingDisplay(in: button.bounds) else { continue }
            button.cacheDisplay(in: button.bounds, to: picture)
            let frame = button.convert(button.bounds, to: root)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            picture.draw(in: NSRect(x: frame.minX, y: root.bounds.height - frame.maxY,
                                    width: frame.width, height: frame.height))
            NSGraphicsContext.restoreGraphicsState()
        }
        try bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }
}
