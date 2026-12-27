import AppKit
import MailCore
import MailUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController?
    private let arguments = CommandLine.arguments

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
                let controller = AppController(model: MailModel(store: store), demo: demo)
                self.controller = controller
                buildMenu(controller)
                controller.start()
                NSApp.activate(ignoringOtherApps: true)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
    }

    private func buildMenu(_ controller: AppController) {
        let bar = NSMenu()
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
            item("Dodaj konto…", #selector(AppController.addAccount), "", target: controller),
            item("Odśwież", #selector(AppController.refresh), "r", target: controller),
            .separator(),
            item("Ukryj", #selector(NSApplication.hide(_:)), "h"),
            item("Zakończ", #selector(NSApplication.terminate(_:)), "q"),
        ])
        // Without these the standard shortcuts do not work in text fields.
        submenu("Edycja", [
            item("Wytnij", #selector(NSText.cut(_:)), "x"),
            item("Kopiuj", #selector(NSText.copy(_:)), "c"),
            item("Wklej", #selector(NSText.paste(_:)), "v"),
            item("Zaznacz wszystko", #selector(NSText.selectAll(_:)), "a"),
        ])
        submenu("Okno", [
            item("Zminimalizuj", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zamknij", #selector(NSWindow.performClose(_:)), "w"),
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
