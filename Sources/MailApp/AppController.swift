import AppKit
import MailCore
import MailUI
import Network

final class MainWindow: NSWindow {
    /// Snapshots need the exact size even on a small CI display.
    var exact = false

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        exact ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}

/// Owns the window and does what the model cannot: network, timers, other apps.
@MainActor
final class AppController: NSObject, NSWindowDelegate, NSMenuItemValidation {
    let model: MailModel
    let root: RootView
    let window: MainWindow
    private let demo: Bool
    private let transport = URLSessionTransport()
    /// For list links from strangers: no token, no cookies, no redirects.
    private let bare = URLSessionTransport(followsRedirects: false)
    private let tokens = KeychainTokenStore()
    private let keys = KeychainTokenStore(service: "dev.slowik.mail-client.ai")
    private static let keyName = "anthropic"
    private var asking: Set<String> = []
    private static let agentPort = 47113, agentTokenName = "mcp"
    private var agentServer: LocalServer?
    private let agentBox = TokenBox("")
    /// The worker's secret, for the syncs running off the main thread.
    private let workerSettings = TokenBox("")
    private var engines: [String: SyncEngine] = [:]
    private var requestedBodies: Set<String> = []
    private var running: Set<String> = []
    private var readTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var syncTask: Task<Void, Never>?
    private var monitor: Any?
    private var timer: Task<Void, Never>?
    private var loginTask: Task<Void, Never>?
    /// The consent for photos in the browser; apart from the sign-in.
    private var photoTask: Task<Void, Never>?
    private var photoAsking: String?

    var onLanguage: () -> Void = {}
    private let notifier = Notifier.shared
    /// The window was closed; the app goes on without it.
    private var closed = false
    /// Keeps App Nap from stretching the timers while there is no window.
    private var awake: NSObjectProtocol?
    private var savedSidebar: SidebarState?

    init(model: MailModel, demo: Bool) {
        self.model = model
        self.demo = demo
        if !demo { model.systemName = NSFullUserName() }
        root = RootView(model: model)
        window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                            backing: .buffered, defer: false)
        super.init()
        window.title = "mail-client"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 760, height: 520)
        window.isReleasedWhenClosed = false
        window.exact = demo
        window.contentView = root
        window.delegate = self
        root.onLayout = { [weak self] in self?.placeWindowButtons() }
        root.pane.onLink = { [weak self] url in
            guard url.scheme?.lowercased() == "mailto" else {
                NSWorkspace.shared.open(url)
                return
            }
            // Written from the account that received the mail.
            self?.model.compose(link: url, account: self?.model.cursor?.accountID)
        }
        model.onChange = { [weak self] in self?.render() }
        model.onEffect = { [weak self] in self?.perform($0) }
        model.background = { work, done in
            Task {
                let error = await Task.detached { () -> Error? in
                    do {
                        try work()
                        return nil
                    } catch {
                        return error
                    }
                }.value
                done(error)
            }
        }
    }

    func start() {
        if !demo { judgeMail() }
        if demo {
            window.center()
        } else {
            let restored = window.setFrameUsingName("main")
            window.setFrameAutosaveName("main")
            // A frame saved on a display that is gone would leave the window out of reach.
            if !restored || !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) {
                window.center()
            }
        }
        window.makeKeyAndOrderFront(nil)
        model.reload()
        installKeyboard()
        guard !demo else { return }
        let store = model.store
        model.background({ try store.resortIfNeeded() }) { [weak model] _ in model?.reload() }
        if model.notifications && !model.accounts.isEmpty { notifier.ask() }
        model.setKey(apiKey() != nil)
        if !demo, let data = try? AppPaths().database.deletingLastPathComponent() {
            Icons.shared.store = IconStore(directory: data.appendingPathComponent("icons"), transport: transport)
            Icons.shared.arrived = { [weak self] in self?.root.repaintAvatars() }
            let photos = PhotoStore(directory: data.appendingPathComponent("photos"), api: transport, images: bare,
                                    tokens: KeychainTokenStore(service: PhotoStore.keychainService))
            Icons.shared.photos = photos
            for account in model.accounts where photos.isOn(account.id) { model.setPhotos(account.id, .on) }
        }
        workerSettings.value = workerSecret() ?? ""
        model.hasWorkerSecret = !workerSettings.value.isEmpty
        notifier.onClick = { [weak self] key in
            self?.showWindow()
            self?.model.reveal(key)
        }
        watchNetwork()
        perform(.sync)
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.syncAll(quietly: true)
                self?.remindOfDays()
            }
        }
    }

    // MARK: Window

    /// Brings back a closed or minimised window.
    @objc func showWindow() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        guard closed else { return }
        closed = false
        root.still = false
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        root.pane.suspended = false
        render()
        placeWindowButtons()
    }

    func windowWillClose(_ notification: Notification) {
        root.still = true
        // Ends editing first, so a half typed address is taken.
        window.makeFirstResponder(nil)
        model.closeOverlay()
        model.closeComposer()
        readTask?.cancel()
        closed = true
        if !demo {
            awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                          reason: "Mail sync and scheduled send")
        }
        root.pane.suspended = true
    }

    // MARK: Menu

    @objc func runMenu(_ item: NSMenuItem) {
        guard let command = item.representedObject as? MenuCommand else { return }
        if command.opensWindow { showWindow() }
        model.run(command)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let command = item.representedObject as? MenuCommand else { return true }
        item.state = model.isChecked(command) ? .on : .off
        // Not under a sheet or an alert.
        guard NSApp.modalWindow == nil, window.attachedSheet == nil else { return false }
        return model.isEnabled(command) && (!closed || command.opensWindow)
    }

    /// Links the system handed to the app. Only the first mailto: opens a message.
    func open(links: [URL]) {
        guard let url = links.first(where: { $0.scheme?.lowercased() == "mailto" }) else { return }
        showWindow()
        model.compose(link: url)
    }

    // MARK: Window buttons

    var windowButtons: [NSButton] {
        [.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
    }

    /// Puts the three buttons on the centre line of the list header. The system would place them
    /// higher, so the title bar is made tall enough to hold them there.
    func placeWindowButtons() {
        let buttons = windowButtons
        guard !window.styleMask.contains(.fullScreen), let bar = buttons.first?.superview,
              let container = bar.superview, let frame = container.superview else { return }
        let centre = CGFloat(WindowLayout.inset + WindowLayout.header / 2)
        let height = centre * 2
        container.frame = NSRect(x: 0, y: frame.bounds.height - height, width: frame.bounds.width, height: height)
        bar.frame = container.bounds
        for (index, button) in buttons.enumerated() {
            button.setFrameOrigin(NSPoint(x: 18 + CGFloat(index) * 20, y: height - centre - button.frame.height / 2))
        }
    }

    func windowDidResize(_ notification: Notification) { placeWindowButtons() }
    func windowDidBecomeKey(_ notification: Notification) { placeWindowButtons() }
    func windowDidExitFullScreen(_ notification: Notification) { placeWindowButtons() }

    private var refreshing: Task<Void, Never>?
    private var syncProblems: [String: String] = [:]
    private let network = NWPathMonitor()
    private var offline = false
    private var lastToast: Toast?
    private var gmailSearch: Task<Void, Never>?

    private func render() {
        serveAgents()
        if !demo { NSApp.dockTile.badgeLabel = model.badge }
        renderToast()
        // Nothing to draw, and drawing would bring the web views back.
        guard !closed else { return }
        if !demo, model.sidebarState != savedSidebar {
            savedSidebar = model.sidebarState
            Preferences.save(model.sidebarState)
        }
        if model.settings == .data, !demo, let url = try? AppPaths().database {
            // The write-ahead log is part of what the mail takes.
            model.databaseSize = [url.path, url.path + "-wal"].reduce(0) {
                $0 + (((try? FileManager.default.attributesOfItem(atPath: $1))?[.size] as? Int64) ?? 0)
            }
        }
        root.update()
        let focus = window.firstResponder as? NSView
        let inSettings = focus?.isDescendant(of: root.settings) == true || focus?.isDescendant(of: root.editor) == true
            || root.pane.note.map { focus?.isDescendant(of: $0.editor) == true } == true
        if model.overlay == nil && model.composer == nil && !inSettings {
            if model.search != nil, model.settings == nil, model.cursor == nil || model.search == "" {
                if window.firstResponder !== root.list.searchField.currentEditor() {
                    window.makeFirstResponder(root.list.searchField)
                }
            } else if model.search == nil || model.settings != nil || model.editor != nil, (window.firstResponder as? NSTextView)?.isEditable == true {
                window.makeFirstResponder(nil)
            }
        }
    }

    private func renderToast() {
        if model.toast != lastToast {
            lastToast = model.toast
            toastTask?.cancel()
            if let seconds = model.toast?.seconds {
                toastTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    if Task.isCancelled { return }
                    // Forgotten first, so the same countdown text still starts a new timer.
                    self?.lastToast = nil
                    self?.model.toastExpired()
                }
            }
        }
    }

    // MARK: Keyboard

    private func installKeyboard() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let code = event.keyCode
            let characters = event.charactersIgnoringModifiers ?? ""
            let flags = event.modifierFlags.rawValue
            let number = event.windowNumber
            let handled = MainActor.assumeIsolated {
                self?.key(code: code, characters: characters, flags: NSEvent.ModifierFlags(rawValue: flags),
                          windowNumber: number) ?? false
            }
            return handled ? nil : event
        }
    }

    private func key(code: UInt16, characters: String, flags: NSEvent.ModifierFlags, windowNumber: Int) -> Bool {
        guard !closed, windowNumber == window.windowNumber, window.attachedSheet == nil,
              !flags.contains(.control), !flags.contains(.option) else { return false }
        let key: Key
        switch code {
        case 123: key = .left
        case 124: key = .right
        case 125: key = .down
        case 126: key = .up
        case 36, 76: key = .enter
        case 53: key = .escape
        default:
            guard let character = characters.lowercased().first else { return false }
            key = .character(character)
        }
        let typing = (window.firstResponder as? NSTextView)?.isEditable == true
        if typing, key == .escape, model.overlay == nil, root.pane.leaveNote() { return true }
        // Enter can come before the list has caught up with the field.
        let typed = root.list.searchField.stringValue
        if typing, key == .enter, model.overlay == nil, model.search != nil, model.search != typed {
            model.setSearch(typed)
        }
        let handled = model.handle(key, command: flags.contains(.command), shift: flags.contains(.shift), typing: typing)
        // Leaving the search field for the results.
        if handled && typing && model.overlay == nil && model.cursor != nil && (key == .enter || key == .down) { window.makeFirstResponder(nil) }
        return handled
    }

    // MARK: Effects

    private func perform(_ effect: Effect) {
        switch effect {
        case .searchGmail(let query, let accountIDs, let request):
            gmailSearch?.cancel()
            guard !demo else { return model.remoteSearched(request, .init(hits: [:], failed: false)) }
            var engines: [String: SyncEngine] = [:]
            for id in accountIDs { engines[id] = try? engine(id) }
            let missing = engines.count < accountIDs.count
            gmailSearch = Task { [weak self, engines] in
                var outcome = await RemoteSearch.run(query, engines: engines)
                if missing { outcome.failed = true }
                if !Task.isCancelled { self?.model.remoteSearched(request, outcome) }
            }
        case .cancelGmailSearch:
            gmailSearch?.cancel()
        case .markReadLater(let key):
            readTask?.cancel()
            readTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { self?.model.markOpenRead(key) }
            }
        case .open(let url):
            NSWorkspace.shared.open(url)
        case .sync:
            guard !demo else { return }
            // Several actions in a row become one upload.
            syncTask?.cancel()
            syncTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { self?.syncAll() }
            }
        case .addAccount:
            addAccount()
        case .addMicrosoftAccount(let email):
            signInMicrosoft(email: email)
        case .addIMAP(let id):
            addIMAP(id)
        case .saveLanguage(let language):
            if !demo { UserDefaults.standard.set(language.rawValue, forKey: "language") }
            onLanguage()
        case .saveReading(let mode):
            if !demo { UserDefaults.standard.set(mode.rawValue, forKey: "reading") }
        case .createLabel(let name, let kind, let accountIDs, let keys, let apply):
            createLabel(name: name, kind: kind, accountIDs: accountIDs, keys: keys, apply: apply)
        case .enablePhotos(let accountID):
            enablePhotos(accountID)
        case .disablePhotos(let accountID):
            forgetPhotos(accountID)
        case .removeAccount(let id):
            engines[id] = nil
            if !demo {
                do {
                    try tokens.delete(id)
                    try tokens.delete(id + "#smtp")
                } catch { return model.reportProblem("\(error)") }
            }
            forgetPhotos(id)
            model.accountRemoved(id)
        case .rebuild:
            perform(.sync)
        case .cancelLogin:
            loginTask?.cancel()
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .revealData:
            if !demo, let url = try? AppPaths().database { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        case .savePreferences:
            if !demo { Preferences.save(model) }
        case .sendDue(let date):
            guard !demo else { return }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow) + 0.2))
                self?.syncAll()
            }
        case .openAttachment(let accountID, let messageID, let attachment, let save):
            guard !demo else { return }
            Task { [weak self] in
                do {
                    guard let self else { return }
                    let data = try await engine(accountID).attachment(messageID, attachment)
                    try Downloads.put(data, named: attachment.filename, save: save)
                } catch {
                    if let self { model.reportProblem(model.text.downloadFailed) }
                }
            }
        case .loadInvitation(let accountID, let messageID, let part):
            guard !demo else { return }
            Task { [weak self] in
                let data = try? await self?.engine(accountID).attachment(messageID, part)
                self?.model.invitationLoaded(messageID, data, accountID: accountID)
            }
        case .loadImages(let accountID, let messageID, let parts):
            guard !demo else { return }
            Task { [weak self] in
                var data: [String: Data] = [:]
                for part in parts {
                    // One that fails stays a chip; no need to report it.
                    data[part.partID] = try? await self?.engine(accountID).attachment(messageID, part)
                }
                self?.model.imagesLoaded(messageID, data)
            }
        case .checkUnsubscribe(let accountID, let messageID, let links):
            guard !demo else { return }
            Task { [weak self] in
                do {
                    guard let self else { return }
                    let post = try await engine(accountID).unsubscribePost(messageID)
                    model.leave(links, post: post, from: accountID)
                } catch {
                    self?.model.unsubscribed(false)
                }
            }
        case .unsubscribe(let url):
            guard !demo else { return }
            Task { [weak self, bare] in
                do {
                    try await UnsubscribeLinks.oneClick(url, transport: bare)
                    self?.model.unsubscribed(true)
                } catch {
                    self?.model.unsubscribed(false)
                }
            }
        case .saveNotifications(let on):
            if !demo {
                UserDefaults.standard.set(on, forKey: "notifications")
                if on { notifier.ask() }
            }
        case .importSignature(let accountID):
            guard !demo, let email = model.accounts.first(where: { $0.id == accountID })?.email else { return }
            Task { [weak self] in
                do {
                    guard let client = try self?.provider(accountID) else { return }
                    let html = try await client.signature(email)
                    self?.model.importedSignature(accountID, html)
                } catch {
                    if let self { model.reportProblem(model.text.signatureFailed) }
                }
            }
        case .importDraft(let accountID, let messageID):
            guard !demo else { return }
            fetch { [weak self] in
                if let draft = try await self?.engine(accountID).importDraft(messageID: messageID) {
                    self?.model.imported(draft)
                }
            }
        case .copyAttachments(let draftID, let accountID, let messageID):
            // The demo has no server: its forward must not wait for one.
            guard !demo else {
                try? model.store.attachAwaited(draftID, [])
                return model.draftFilesChanged(draftID)
            }
            Task { [weak self] in
                do {
                    try await self?.engine(accountID).copyAttachments(of: messageID, to: draftID)
                    self?.model.draftFilesChanged(draftID)
                } catch {
                    self?.model.filesFailed(draftID)
                }
            }
        case .applyRule(let rule, let threads):
            applyRule(rule, to: threads)
        case .askKey:
            askKey()
        case .askWorkerSecret:
            askWorkerSecret()
        case .checkWorker:
            guard !demo else { return }
            guard let worker = worker() else { return model.setWorker(.failed(model.text.keyMissing)) }
            Task { [weak self] in
                do {
                    let accounts = try await worker.health()
                    self?.model.setWorker(.reachable(accounts))
                } catch {
                    self?.model.setWorker(.failed(error.localizedDescription))
                }
            }
        case .release(let draftID, let then):
            guard !demo, let worker = worker(), let draft = try? model.store.draft(draftID) else {
                return model.released(draftID, then: then, ok: false)
            }
            Task { [weak self] in
                guard let self else { return }
                let handover = Handover(accountID: draft.accountID, email: draft.accountID, store: model.store, worker: worker)
                let ok = (try? await handover.release(draftID)) ?? false
                model.released(draftID, then: then, ok: ok)
            }
        case .summarize(let key, let language):
            write(.summary, thread: key, accountID: key.accountID, language: language) { [weak self] text, problem in
                self?.model.summarized(key, text, problem: problem)
            }
        case .writeDraft(let draftID, let thread, let accountID, let wish, let rewriting, let language):
            let task = rewriting.map { AITask.rewrite(wish: wish, text: $0) } ?? .draft(wish: wish)
            write(task, thread: thread, accountID: accountID, language: language) { [weak self] text, problem in
                self?.model.wrote(draftID, text, problem: problem)
            }
        case .brief(let company, let accountID, let language):
            brief(company, accountID: accountID, language: language)
        case .renameLabel(let labels, let old, let new):
            rename(labels, from: old, to: new)
        case .deleteLabel(let labels, let name):
            delete(labels, name: name)
        case .tidy(let keys):
            tidy(keys)
        case .untidy(let changes):
            untidy(changes)
        case .copyAgentSetup:
            guard let token = agentToken() else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("claude mcp add --transport http mail-client "
                + "http://127.0.0.1:\(Self.agentPort)\(MCPService.path) --header \"Authorization: Bearer \(token)\"", forType: .string)
        case .newAgentToken:
            guard !demo else { return }
            do { try keys.delete(Self.agentTokenName) } catch { return model.reportProblem("\(error)") }
            // Without a new one the old must not keep working.
            agentBox.value = agentToken() ?? ""
        case .tryAI(let rule):
            tryAI(rule)
        case .answerReview(let item, let value):
            answer(item, value)
        case .loadBodies(let accountID, let messageIDs):
            loadBodies(accountID: accountID, messageIDs: messageIDs)
        }
    }

    /// Runs rules. Labels they name are made by the account's provider; the demo has none.
    private func runner() -> RuleRunner {
        let demo = demo
        return RuleRunner(store: model.store) { [weak self] account, name, kind in
            if demo { return MailLabel(id: "demo-\(name)", name: name, isSystem: false, kind: .label) }
            guard let client = try await self?.provider(account) else { throw CancellationError() }
            return try await client.createLabel(name, kind: kind)
        }
    }

    private func applyRule(_ rule: Rule, to threads: [ThreadKey]) {
        let runner = runner()
        Task { [weak self] in
            do {
                let changes = try await Task.detached { try await runner.apply(rule, to: threads) }.value
                self?.model.applied(changes)
            } catch {
                if let self { model.reportProblem(model.text.labelFailed(rule.name, error.localizedDescription)) }
            }
        }
    }

    // MARK: Worker

    private static let workerKeyName = "worker"

    private func workerSecret() -> String? { demo ? nil : (try? keys.refreshToken(Self.workerKeyName)) ?? nil }

    private func worker() -> WorkerClient? {
        workerSecret().flatMap { WorkerClient(address: model.workerAddress, secret: $0, transport: transport) }
    }

    private func askWorkerSecret() {
        guard !demo else { return }
        let alert = NSAlert()
        alert.messageText = model.text.workerSecretLabel
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: model.text.save)
        alert.addButton(withTitle: model.text.cancelChoice)
        if model.hasWorkerSecret { alert.addButton(withTitle: model.text.remove) }
        alert.window.initialFirstResponder = field
        let answer = alert.runModal()
        do {
            switch answer {
            case .alertFirstButtonReturn:
                let secret = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !secret.isEmpty else { return }
                try keys.save(secret, for: Self.workerKeyName)
                model.hasWorkerSecret = true
                workerSettings.value = secret
            case .alertThirdButtonReturn:
                try keys.delete(Self.workerKeyName)
                model.hasWorkerSecret = false
                workerSettings.value = ""
            default: return
            }
            model.setWorker(.unknown)
        } catch {
            model.reportProblem("\(error)")
        }
    }

    // MARK: Agents

    /// The token of the server, made the first time it is needed.
    private func agentToken() -> String? {
        guard !demo else { return "demo" }
        do {
            if let token = try keys.refreshToken(Self.agentTokenName) { return token }
            var random = SystemRandomNumberGenerator()
            let token = (0..<4).map { _ in String(format: "%016llx", random.next() as UInt64) }.joined()
            try keys.save(token, for: Self.agentTokenName)
            return token
        } catch {
            // The state first: reporting redraws, and a redraw starts the server.
            model.setAgentServer(.failed)
            model.reportProblem("\(error)")
            return nil
        }
    }

    /// Listens only while some account is open to agents.
    private func serveAgents() {
        guard !demo else { return }
        guard model.accounts.contains(where: \.agent) else {
            agentServer?.stop()
            agentServer = nil
            return model.setAgentServer(.off)
        }
        guard agentServer == nil, model.agentServer == .off, let token = agentToken() else { return }
        agentBox.value = token
        let model = model, box = agentBox
        do {
            agentServer = try LocalServer(port: Self.agentPort) { port in
                MCPService(port: port, token: box.value, tools: MailModel.agentTools) { name, arguments in
                    await model.agentCall(name, arguments)
                }
            }
            model.setAgentServer(.listening)
        } catch {
            model.setAgentServer(.portBusy)
        }
    }

    // MARK: AI

    private func apiKey() -> String? {
        demo ? nil : try? keys.refreshToken(Self.keyName)
    }

    private func aiRunner() -> AIRunner? {
        apiKey().map { AIRunner(rules: runner(), client: AIClient(transport: transport, apiKey: $0)) }
    }

    private func askKey() {
        guard !demo else { return }
        let alert = NSAlert()
        alert.messageText = model.text.keyTitle
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: model.text.save)
        alert.addButton(withTitle: model.text.cancelChoice)
        if model.hasKey { alert.addButton(withTitle: model.text.remove) }
        alert.window.initialFirstResponder = field
        let answer = alert.runModal()
        do {
            switch answer {
            case .alertFirstButtonReturn:
                let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty else { return }
                try keys.save(key, for: Self.keyName)
                model.setKey(true)
                perform(.sync)
            case .alertThirdButtonReturn:
                try keys.delete(Self.keyName)
                model.setKey(false)
            default:
                break
            }
        } catch {
            model.reportProblem("\(error)")
        }
    }

    /// What stopped the model, in words.
    private func write(_ task: AITask, thread: ThreadKey?, accountID: String, language: String,
                       done: @escaping @MainActor (String?, String?) -> Void) {
        guard !demo, let runner = aiRunner() else { return done(nil, model.text.keyMissing) }
        Task { [weak self] in
            do {
                let text = try await runner.write(task, thread: thread, accountID: accountID, language: language)
                done(text, nil)
                self?.model.reload()
            } catch {
                done(nil, self?.explain(error))
            }
        }
    }

    private func brief(_ company: String, accountID: String?, language: String) {
        guard !demo, let runner = aiRunner() else { return model.briefed(company, nil, problem: model.text.keyMissing) }
        Task { [weak self] in
            do {
                let text = try await runner.brief(company, accountID: accountID, language: language)
                self?.model.briefed(company, text)
            } catch {
                if let self { model.briefed(company, nil, problem: explain(error)) }
            }
        }
    }

    private func explain(_ error: Error) -> String {
        if error is AIRunner.Stop { return model.text.aiLimitReached }
        guard let error = error as? AIError else { return model.text.aiFailed(error.localizedDescription) }
        return switch error {
        case .key: model.text.aiKeyRejected
        case .busy: model.text.aiBusy
        case .request(let detail): model.text.aiFailed(detail)
        }
    }

    /// Questions waiting for the model. Apart from the sync, so mail never waits for it.
    private func askModel(_ accountID: String) {
        guard !asking.contains(accountID), model.accounts.first(where: { $0.id == accountID })?.ai == true, let runner = aiRunner() else { return }
        asking.insert(accountID)
        Task { [weak self] in
            defer { self?.asking.remove(accountID) }
            do {
                let changed = try await runner.run(accountID)
                self?.refreshSoon()
                if changed {
                    try await self?.engine(accountID).sync()
                }
                // Last: rules and their labels never wait for it.
                guard let language = self?.model.language.name else { return }
                if try await runner.readNew(accountID, language: language) { self?.refreshSoon() }
                if try await runner.proposeReplies(accountID, language: language) { self?.refreshSoon() }
            } catch AIError.busy {
                // Tried again after the next sync.
            } catch {
                if let self {
                    model.refresh()
                    model.reportProblem(explain(error))
                }
            }
        }
    }

    private func tryAI(_ rule: Rule) {
        guard let runner = aiRunner() else {
            // The demo asks nobody.
            return model.tried(rule, RuleTrial())
        }
        Task { [weak self] in
            do {
                let trial = try await runner.trial(rule)
                self?.model.tried(rule, trial)
                self?.model.reload()
            } catch {
                if let self { model.tried(rule, nil, problem: explain(error)) }
            }
        }
    }

    private func answer(_ item: ReviewItem, _ value: String) {
        let runner = runner()
        Task { [weak self] in
            do {
                let changed = try await runner.answer(item, value)
                self?.model.answered(changed: changed)
            } catch {
                if let self {
                    model.reload()
                    model.reportProblem(model.text.labelFailed(item.ruleName, error.localizedDescription))
                }
            }
        }
    }

    /// Something asked for by the user that needs the server.
    private func fetch(_ work: @escaping () async throws -> Void) {
        Task { [weak self] in
            do { try await work() } catch {
                if let self { model.reportProblem(model.text.bodyFailed) }
            }
        }
    }

    private func rename(_ labels: [LabelRef], from old: String, to new: String) {
        Task { [weak self] in
            guard let self else { return }
            do {
                for label in labels {
                    let name = new + label.name.dropFirst(old.count)
                    if !demo && !label.isLocal { try await provider(label.accountID).renameLabel(label.id, to: name) }
                    try model.store.renameLabel(label, to: name)
                }
                model.labelRenamed(from: old, to: new)
            } catch {
                // What was renamed stays so; asking again does the rest, and only then the rules follow.
                model.reload()
                model.reportProblem(model.text.labelEditFailed(old, error.localizedDescription))
            }
        }
    }

    private func delete(_ labels: [LabelRef], name: String) {
        let store = model.store
        Task { [weak self] in
            guard let self else { return }
            do {
                // First, or a sync in between would let a rule make the label again.
                try store.switchOffRules(using: name)
                for label in labels {
                    if !demo && !label.isLocal { try await provider(label.accountID).deleteLabel(label.id) }
                    try await Self.drop(label, in: store)
                }
                model.labelDeleted(name)
            } catch {
                model.reload()
                model.reportProblem(model.text.labelEditFailed(name, error.localizedDescription))
            }
        }
    }

    private nonisolated static func drop(_ label: LabelRef, in store: MailStore) async throws {
        try await Task.detached { while try store.dropLabel(label) {} }.value
    }

    /// After an update that looks for other words: what is already here is judged by them, a little at a time.
    private func judgeMail() {
        let store = model.store
        Task { [weak self] in
            let changed = await Task.detached(priority: .utility) {
                var changed = false
                while (try? store.judgeSome()) == true {
                    changed = true
                    try? await Task.sleep(for: .milliseconds(30))
                }
                return changed
            }.value
            if changed { self?.model.refresh() }
        }
    }

    /// In parts off the main thread: each holds the store for a moment only.
    private func tidy(_ keys: [ThreadKey]) {
        let store = model.store, batch = UUID().uuidString
        Task { [weak self] in
            var changes: [LabelChange] = [], done = 0, problem: String?
            do {
                let listed = try await Task.detached { try store.newestMail(keys) }.value
                for start in stride(from: 0, to: keys.count, by: 50) {
                    let part = Array(keys[start..<min(start + 50, keys.count)])
                    // What is done so far can be undone, also when a later part fails.
                    changes += try await Task.detached { try store.tidy(part, batch: batch, listed: listed) }.value
                    done += part.count
                    guard start % 500 == 0 || done == keys.count else { continue }
                    self?.model.tidyProgress(done)
                }
            } catch { problem = "\(error)" }
            self?.model.tidied(changes, threads: done)
            if let problem { self?.model.reportProblem(problem) }
            self?.perform(.sync)
        }
    }

    private func untidy(_ changes: [LabelChange]) {
        let store = model.store
        Task { [weak self] in
            var problem: String?
            do { try await Self.untidy(changes, in: store) } catch { problem = "\(error)" }
            self?.model.untidied()
            if let problem { self?.model.reportProblem(problem) }
            self?.perform(.sync)
        }
    }

    private nonisolated static func untidy(_ changes: [LabelChange], in store: MailStore) async throws {
        try await Task.detached {
            for start in stride(from: 0, to: changes.count, by: 50) {
                try store.untidy(Array(changes[start..<min(start + 50, changes.count)]))
            }
        }.value
    }

    /// What is due today or tomorrow, once, after nine. Also with the window in front: it is no news in the list.
    private func remindOfDays() {
        guard model.notifications else { return }
        let notices = model.dueNotices()
        if !notices.isEmpty { notifier.post(notices) }
    }

    private func announce(_ messages: [Message], _ accountID: String) {
        // Nothing to say about mail that is already in front of the user.
        guard model.notifications, !(NSApp.isActive && window.isKeyWindow) else { return }
        notifier.post(Notice.list(for: messages, accountID: accountID, text: model.text))
    }

    private func oauth() throws -> OAuth {
        let data = try Data(contentsOf: try AppPaths().config)
        return OAuth(config: try JSONDecoder().decode(OAuthClientConfig.self, from: data), transport: transport)
    }

    private func provider(_ accountID: String) throws -> any MailProvider {
        guard let account = try model.store.accounts().first(where: { $0.id == accountID }) else {
            throw ProviderError.notFound
        }
        return try Providers.make(account, store: model.store, transport: transport, tokens: tokens,
                                  oauth: { try self.oauth() })
    }

    /// One engine per account, so overlapping syncs share a run.
    private func engine(_ accountID: String) throws -> SyncEngine {
        if let engine = engines[accountID] { return engine }
        // Read on each sync, so a changed address or secret counts at once.
        let settings = workerSettings, transport = transport, store = model.store
        let progress: @Sendable (SyncEngine.Progress) -> Void = { [weak self] progress in
            Task { @MainActor in
                if self?.running.contains(accountID) == true {
                    self?.model.noteSyncProgress(accountID, progress.processed)
                    self?.refreshSoon()
                }
            }
        }
        let worker: @Sendable () -> WorkerClient? = {
            settings.value.isEmpty ? nil
                : (try? store.workerAddress()).flatMap {
                    WorkerClient(address: $0, secret: settings.value, transport: transport)
                }
        }
        let engine = SyncEngine(accountID: accountID, store: store, client: try provider(accountID),
                                progress: progress, worker: worker) { [weak self] messages in
            Task { @MainActor in self?.announce(messages, accountID) }
        }
        engines[accountID] = engine
        return engine
    }

    /// Thirty accounts end their syncs one after another: the window reads the store once for all that end
    /// within a moment. What the owner does is shown at once, elsewhere.
    private func refreshSoon() {
        guard refreshing == nil else { return }
        refreshing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.refreshing = nil
            self?.model.refresh()
        }
    }

    /// An account that works takes back only its own trouble, and what was said of anything but a sync.
    private func worked(_ accountID: String) {
        let own = syncProblems.removeValue(forKey: accountID)
        guard let shown = model.problem, shown == own || !syncProblems.values.contains(shown) else { return }
        model.reportProblem(syncProblems.values.sorted().first)
    }

    /// `quietly`: by the clock. An account still busy is left alone then; what the owner did since asks for
    /// one more round.
    private func syncAll(quietly: Bool = false) {
        if quietly && offline {
            // What is due comes back also without the network.
            for account in model.accounts where (try? model.store.wakeSnoozed(account.id, now: Date())) == true { refreshSoon() }
            return
        }
        for account in model.accounts {
            if !running.insert(account.id).inserted {
                if !quietly { Task { [weak self] in try? await self?.engine(account.id).sync() } }
                continue
            }
            Task { [weak self] in
                defer { self?.running.remove(account.id) }
                do {
                    try await self?.engine(account.id).sync()
                    self?.worked(account.id)
                    self?.askModel(account.id)
                    self?.refreshPhotos(account.id)
                } catch AuthError.reauthorizationRequired {
                    self?.syncProblems[account.id] = nil
                } catch {
                    if let self {
                        let text = model.text.syncFailed(account.email, error.localizedDescription)
                        syncProblems[account.id] = text
                        model.reportProblem(text)
                    }
                }
                // Also after a failure: what came back from a snooze came back without the network.
                self?.model.noteSyncProgress(account.id, nil)
                self?.refreshSoon()
            }
        }
    }

    /// After sleep, or when the network is back, mail is not waited for until the next minute.
    private func watchNetwork() {
        network.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            Task { @MainActor in
                guard let self, self.offline != offline else { return }
                self.offline = offline
                if !offline { self.syncAll(quietly: true) }
            }
        }
        network.start(queue: .global(qos: .utility))
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func woke() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.syncAll(quietly: true)
        }
    }

    private func loadBodies(accountID: String, messageIDs: [String]) {
        guard !demo else { return }
        for id in messageIDs where !requestedBodies.contains("\(accountID)/\(id)") {
            requestedBodies.insert("\(accountID)/\(id)")
            Task { [weak self] in
                do {
                    try await self?.engine(accountID).loadBody(id)
                    self?.model.reload()
                } catch {
                    self?.requestedBodies.remove("\(accountID)/\(id)")
                    self?.model.bodyFailed(accountID: accountID, messageID: id)
                }
            }
        }
    }

    private func createLabel(name: String, kind: LabelKind, accountIDs: [String], keys: [ThreadKey], apply: Bool) {
        Task { [weak self] in
            guard let self else { return }
            do {
                for accountID in accountIDs {
                    var label = demo
                        ? MailLabel(id: "demo-\(name)", name: name, isSystem: false, kind: kind)
                        : try await provider(accountID).createLabel(name, kind: kind)
                    label.kind = kind
                    try model.store.addLabel(accountID, label)
                }
                if apply { model.apply(name: name, as: kind, on: keys) } else { model.reload() }
            } catch {
                model.reportProblem(model.text.labelFailed(name, error.localizedDescription))
            }
        }
    }

    @objc func addAccount() {
        showWindow()
        guard !demo else { return alert(model.text.demoTitle, model.text.demoText) }
        let oauth: OAuth
        do { oauth = try self.oauth() } catch {
            let path = (try? AppPaths().config.path) ?? "~/.config/mail-client/config.json"
            // A file that is there and wrong is not the same as no file.
            return loginFailed(FileManager.default.fileExists(atPath: path)
                ? model.text.oauthUnreadable(path)
                : model.text.oauthMissing + ". " + model.text.createFile(path))
        }
        let done = model.text.loginDone
        // A second click starts over, with a new listener and a new browser tab.
        loginTask?.cancel()
        model.setLogin(.waiting)
        loginTask = Task { [weak self] in
            guard let self else { return }
            do {
                let listener = try LoopbackListener()
                let attempt = oauth.authorizationRequest(redirectURI: listener.redirectURI)
                NSWorkspace.shared.open(attempt.url)
                let waiting = Task.detached { try listener.waitForRedirect(done: done) }
                let query = try await withTaskCancellationHandler { try await waiting.value } onCancel: { waiting.cancel() }
                let granted = try await oauth.exchange(redirect: query, for: attempt)
                let profile = try await GmailClient(transport: transport, tokens: OneToken(token: granted.access)).profile()
                let id = profile.emailAddress.lowercased()
                guard let refresh = granted.refresh, !Task.isCancelled else { return }
                try tokens.save(refresh, for: id)
                let first = model.accounts.isEmpty
                try model.store.addAccount(id: id, email: profile.emailAddress)
                engines[id] = nil
                model.setLogin(.idle)
                model.reload()
                if first { model.seedSplits() }
                NSApp.activate(ignoringOtherApps: true)
                if model.notifications { notifier.ask() }
                perform(.sync)
            } catch {
                if !Task.isCancelled { loginFailed("\(error)") }
            }
        }
    }

    @objc func addMicrosoftAccount() {
        model.signIn(.microsoft)
    }

    private func signInMicrosoft(email: String?) {
        showWindow()
        guard !demo else { return alert(model.text.demoTitle, model.text.demoText) }
        let data = (try? AppPaths().config).flatMap { try? Data(contentsOf: $0) }
        guard let config = data.flatMap(MicrosoftConfig.read) else {
            let path = (try? AppPaths().config.path) ?? "~/.config/mail-client/config.json"
            return loginFailed(model.text.microsoftMissing + ". " + model.text.createFile(path))
        }
        let done = model.text.loginDone
        let oauth = MicrosoftOAuth(config: config, transport: transport)
        // A second click starts over, with a new listener and a new browser tab.
        loginTask?.cancel()
        model.setLogin(.waiting)
        loginTask = Task { [weak self] in
            guard let self else { return }
            do {
                let listener = try LoopbackListener()
                let attempt = oauth.authorizationRequest(port: listener.port, loginHint: email)
                NSWorkspace.shared.open(attempt.url)
                let waiting = Task.detached { try listener.waitForRedirect(done: done) }
                let query = try await withTaskCancellationHandler { try await waiting.value } onCancel: { waiting.cancel() }
                let grant = try await oauth.grant(redirect: query, for: attempt)
                guard !Task.isCancelled else { return }
                let first = model.accounts.isEmpty
                let id = try oauth.addAccount(grant, store: model.store, tokens: tokens)
                engines[id] = nil
                model.setLogin(.idle)
                model.reload()
                if first { model.seedSplits() }
                NSApp.activate(ignoringOtherApps: true)
                if model.notifications { notifier.ask() }
                perform(.sync)
            } catch MicrosoftSignInError.adminConsentRequired {
                if !Task.isCancelled { loginFailed(model.text.microsoftAdminConsent) }
            } catch {
                if !Task.isCancelled { loginFailed("\(error)") }
            }
        }
    }

    // MARK: IMAP

    @objc func addIMAPAccount() { addIMAP(nil) }

    private func addIMAP(_ accountID: String?) {
        showWindow()
        guard !demo else { return alert(model.text.demoTitle, model.text.demoText) }
        guard window.attachedSheet == nil else { return }
        let account = model.accounts.first { $0.id == accountID }
        let view = IMAPFormView(form: account.map { IMAPForm(account: $0) } ?? IMAPForm(), text: model.text)
        let sheet = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                             styleMask: [.titled], backing: .buffered, defer: false)
        sheet.contentView = view
        var work: Task<Void, Never>?
        view.cancel = { [weak self, weak sheet] in
            work?.cancel()
            if let sheet { self?.window.endSheet(sheet) }
        }
        view.submit = { [weak self, weak view, weak sheet] in
            guard let self, let view, let setup = view.form.setup, !view.form.busy else { return }
            let store = model.store, tokens = self.tokens, form = view.form
            view.update {
                $0.busy = true
                $0.error = nil
            }
            work = Task { [weak self, weak view, weak sheet] in
                do {
                    var chosen = form.roles
                    if form.found == nil {
                        let found = try await setup.check(store)
                        if Task.isCancelled { return }
                        // Nothing to ask about when the server marks every folder.
                        if !found.open.isEmpty { view?.update { $0.accept(found) }; return }
                        chosen = [:]
                    }
                    let first = self?.model.accounts.isEmpty == true
                    try await setup.add(store, tokens: tokens, chosen: chosen)
                    guard let self, let sheet else { return }
                    window.endSheet(sheet)
                    imapAdded(setup.id, first: first)
                } catch {
                    let text = self?.model.text
                    if let text, !Task.isCancelled { view?.update { $0.failed(error, text) } }
                }
            }
        }
        window.beginSheet(sheet)
        view.focus()
    }

    private func imapAdded(_ id: String, first: Bool) {
        engines[id] = nil
        model.reload()
        if first { model.seedSplits() }
        if model.notifications { notifier.ask() }
        perform(.sync)
    }

    private func loginFailed(_ reason: String) {
        model.setLogin(.failed(reason))
        // With accounts there is no first-run screen to say it on.
        if !model.accounts.isEmpty || model.settings != nil {
            alert(model.text.loginFailed, reason)
            model.setLogin(.idle)
        }
    }

    // MARK: Colleague photos

    private func enablePhotos(_ id: String) {
        // One consent at a time: the one left behind goes back to off.
        if let other = photoAsking, other != id { model.setPhotos(other, .off) }
        photoTask?.cancel()
        photoAsking = nil
        guard !demo, let store = Icons.shared.photos, let oauth = try? self.oauth(),
              let email = model.accounts.first(where: { $0.id == id })?.email else { return model.setPhotos(id, .off) }
        photoAsking = id
        let done = model.text.loginDone
        photoTask = Task { [weak self] in
            var state = PhotoState.on
            do {
                let listener = try LoopbackListener()
                let attempt = oauth.directoryRequest(redirectURI: listener.redirectURI, loginHint: email)
                NSWorkspace.shared.open(attempt.url)
                let waiting = Task.detached { try listener.waitForRedirect(done: done) }
                let query = try await withTaskCancellationHandler { try await waiting.value } onCancel: { waiting.cancel() }
                try await store.enable(id, oauth: oauth, redirect: query, for: attempt)
            } catch {
                // The listener gave up waiting, or Google said why.
                state = .failed(error as? PhotoProblem ?? .refused)
            }
            guard !Task.isCancelled, let self else { return }
            photoAsking = nil
            Icons.shared.forgetPhotos()
            model.setPhotos(id, state)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func forgetPhotos(_ id: String) {
        if photoAsking == id {
            photoTask?.cancel()
            photoAsking = nil
        }
        guard !demo, let store = Icons.shared.photos else { return }
        Task { [weak self] in
            do { try await store.remove(id) } catch { self?.model.reportProblem("\(error)") }
            Icons.shared.forgetPhotos()
        }
    }

    private func refreshPhotos(_ id: String) {
        guard model.photos[id] == .on, let store = Icons.shared.photos, let oauth = try? self.oauth() else { return }
        Task { [weak self] in
            let result = await store.refresh(id, oauth: oauth)
            // Turned off while it was asking.
            guard let self, model.photos[id] == .on else { return }
            switch result {
            case .unchanged: break
            case .updated: Icons.shared.forgetPhotos()
            case .failed(let problem): model.setPhotos(id, .failed(problem))
            }
        }
    }

    @objc func refresh() { perform(.sync) }

    @objc func showSettings() {
        showWindow()
        model.showSettings()
    }

    private func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}

private struct OneToken: AccessTokenProvider {
    let token: String
    func accessToken() async throws -> String { token }
    func invalidate() async {}
}
