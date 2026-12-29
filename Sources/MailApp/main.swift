import AppKit
import MailCore
import MailUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController?
    private let arguments = CommandLine.arguments
    /// Links that arrived before the window was there.
    private var links: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        if let controller { controller.open(links: urls) } else { links += urls }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            await HTMLView.prepare()
            do {
                if let index = arguments.firstIndex(of: "--snapshot"), arguments.count > index + 1 {
                    try await Snapshot.run(directory: arguments[index + 1])
                    exit(0)
                }
                if let index = arguments.firstIndex(of: "--bench"), arguments.count > index + 1 {
                    try await Bench.run(directory: arguments[index + 1])
                    exit(0)
                }
                if arguments.contains("--smoke") {
                    try await Smoke.run()
                    exit(0)
                }
                let demo = arguments.contains("--demo")
                let store = demo ? try DemoMail.store() : try MailStore(path: try AppPaths().database.path)
                let model = MailModel(store: store)
                if demo { DemoMail.splits(model) }
                // English unless chosen otherwise; `--lang pl` overrides for one run.
                let chosen = arguments.firstIndex(of: "--lang").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
                model.language = Language(rawValue: chosen ?? UserDefaults.standard.string(forKey: "language") ?? "") ?? .en
                if !demo { Preferences.load(into: model) }
                let controller = AppController(model: model, demo: demo)
                controller.onLanguage = { [weak controller] in
                    if let controller { MainMenu.build(controller) }
                }
                self.controller = controller
                MainMenu.build(controller)
                controller.start()
                controller.open(links: links)
                links = []
                NSApp.activate(ignoringOtherApps: true)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
    }

    /// The delegate for notifications must be there before the launch ends, or the click that
    /// started the app is lost.
    func applicationWillFinishLaunching(_ notification: Notification) {
        if !["--snapshot", "--bench", "--smoke"].contains(where: { arguments.contains($0) }) { _ = Notifier.shared }
    }

    /// Sync, snooze and scheduled send go on without the window. Snapshots and benchmarks exit
    /// by themselves.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showWindow()
        return false
    }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.setActivationPolicy(.regular)
application.delegate = delegate
application.run()
