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
                let demo = arguments.contains("--demo")
                let store = demo ? try DemoMail.store() : try MailStore(path: try AppPaths().database.path)
                let model = MailModel(store: store)
                if demo { DemoMail.splits(model) }
                // English unless chosen otherwise; `--lang pl` overrides for one run.
                let chosen = arguments.firstIndex(of: "--lang").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
                model.language = Language(rawValue: chosen ?? UserDefaults.standard.string(forKey: "language") ?? "") ?? .en
                if !demo { Preferences.load(into: model) }
                let controller = AppController(model: model, demo: demo)
                controller.onLanguage = { [weak self, weak controller] in
                    if let controller { self?.buildMenu(controller) }
                }
                self.controller = controller
                buildMenu(controller)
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

    private func buildMenu(_ controller: AppController) {
        let bar = NSMenu()
        let text = controller.model.text
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            item.submenu = menu
            bar.addItem(item)
        }
        func item(_ title: String, _ action: Selector, _ key: String, target: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            return item
        }
        submenu("mail-client", [
            item(text.settings + "…", #selector(AppController.showSettings), ",", target: controller),
            item(text.menuAddAccount, #selector(AppController.addAccount), "", target: controller),
            item(text.refresh, #selector(AppController.refresh), "r", target: controller),
            .separator(),
            item(text.menuHide, #selector(NSApplication.hide(_:)), "h"),
            item(text.menuQuit, #selector(NSApplication.terminate(_:)), "q"),
        ])
        // Without these the standard shortcuts do not work in text fields.
        submenu(text.menuEdit, [
            item(text.menuUndo, Selector(("undo:")), "z"),
            item(text.menuRedo, Selector(("redo:")), "Z"),
            .separator(),
            item(text.menuCut, #selector(NSText.cut(_:)), "x"),
            item(text.menuCopy, #selector(NSText.copy(_:)), "c"),
            item(text.menuPaste, #selector(NSText.paste(_:)), "v"),
            item(text.menuSelectAll, #selector(NSText.selectAll(_:)), "a"),
        ])
        submenu(text.menuWindow, [
            item(text.menuMinimize, #selector(NSWindow.performMiniaturize(_:)), "m"),
            item(text.menuClose, #selector(NSWindow.performClose(_:)), "w"),
        ])
        NSApp.mainMenu = bar
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !arguments.contains("--snapshot") && !arguments.contains("--bench")
    }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.setActivationPolicy(.regular)
application.delegate = delegate
application.run()
