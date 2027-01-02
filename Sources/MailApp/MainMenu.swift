import AppKit
import MailCore
import MailUI

/// The menu bar. What an item does and when is in `MenuCommand`, so it is tested without a Mac.
@MainActor
enum MainMenu {
    static func build(_ controller: AppController) {
        let bar = NSMenu()
        let model = controller.model, text = model.text
        @discardableResult
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            item.submenu = menu
            bar.addItem(item)
            return menu
        }
        func item(_ title: String, _ action: Selector, _ key: String, target: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            return item
        }
        func command(_ command: MenuCommand, _ key: String = "") -> NSMenuItem {
            let entry = item(model.title(command), #selector(AppController.runMenu(_:)), key, target: controller)
            entry.representedObject = command
            // A badge, not a key equivalent: a bare letter must reach the text field being typed in.
            if let hint = model.keyHint(command) { entry.badge = NSMenuItemBadge(string: hint) }
            return entry
        }
        submenu("mail-client", [
            item(text.settings + "…", #selector(AppController.showSettings), ",", target: controller),
            item(text.menuAddAccount, #selector(AppController.addAccount), "", target: controller),
            item(text.addMicrosoftAccount + "…", #selector(AppController.addMicrosoftAccount), "", target: controller),
            item(text.menuAddIMAP, #selector(AppController.addIMAPAccount), "", target: controller),
            item(text.refresh, #selector(AppController.refresh), "r", target: controller),
            .separator(),
            item(text.menuHide, #selector(NSApplication.hide(_:)), "h"),
            item(text.menuQuit, #selector(NSApplication.terminate(_:)), "q"),
        ])
        submenu(text.menuFile, [command(.newMessage, "n")])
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
        submenu(text.menuMessage, [
            command(.reply), command(.replyAll), command(.forward),
            .separator(),
            command(.archive), command(.finish), command(.snooze), command(.followUp), command(.labels), command(.moveToFolder),
            .separator(),
            command(.star), command(.toggleRead), command(.spam), command(.trash),
        ])
        let modes: [NSMenuItem] = ReadingMode.allCases.map { command(.reading($0)) }
        let view: [NSMenuItem] = [command(.sidebar), .separator()]
        submenu(text.menuView, view + modes)
        let boxes: [Mailbox] = [.inbox, .looseEnds, .starred, .drafts, .sent, .snoozed, .scheduled, .allMail, .trash]
        let places: [NSMenuItem] = boxes.enumerated().map { command(.go($0.element), String($0.offset + 1)) }
        let search: [NSMenuItem] = [.separator(), command(.search)]
        submenu(text.menuGo, places + search)
        submenu(text.menuWindow, [
            item(text.menuMinimize, #selector(NSWindow.performMiniaturize(_:)), "m"),
            item(text.menuClose, #selector(NSWindow.performClose(_:)), "w"),
            .separator(),
            item(text.menuMainWindow, #selector(AppController.showWindow), "0", target: controller),
        ])
        NSApp.helpMenu = submenu(text.menuHelp, [command(.shortcuts)])
        NSApp.mainMenu = bar
    }
}
