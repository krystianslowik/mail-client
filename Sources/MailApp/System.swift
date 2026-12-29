import AppKit
import MailCore
import MailUI
import UserNotifications

/// System notifications. They need an app bundle, so a bare `swift run` has none.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = Notifier()

    /// Set once the mail is loaded; a click made earlier waits for it.
    @MainActor var onClick: ((ThreadKey?) -> Void)? {
        didSet { deliver() }
    }
    @MainActor private var clicked: ThreadKey??

    @MainActor
    private func deliver() {
        guard let onClick, let key = clicked else { return }
        clicked = nil
        onClick(key)
    }

    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    override init() {
        super.init()
        center?.delegate = self
    }

    func ask() {
        center?.requestAuthorization(options: [.alert, .sound, .badge]) { @Sendable _, _ in }
    }

    func post(_ notices: [Notice]) {
        for notice in notices {
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.subtitle = notice.subtitle
            content.body = notice.body
            content.sound = .default
            if let key = notice.thread { content.userInfo = ["account": key.accountID, "thread": key.threadID] }
            center?.add(UNNotificationRequest(identifier: notice.id, content: content, trigger: nil))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let account = info["account"] as? String, thread = info["thread"] as? String
        Task { @MainActor in
            self.clicked = .some(account.flatMap { a in thread.map { ThreadKey(a, $0) } })
            self.deliver()
        }
        completionHandler()
    }

    /// Without this nothing is shown while the app is in front, as it is after closing its window.
    /// What is already on screen is not posted at all.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

/// Attachments on disk. Everything written is quarantined, so macOS checks it like any download.
enum Downloads {
    static func put(_ data: Data, named raw: String, save: Bool) throws {
        let files = FileManager.default
        let name = SafeFile.name(raw)
        var folder: URL
        if save {
            folder = try files.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        } else {
            folder = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("mail-client/attachments/\(UUID().uuidString)", isDirectory: true)
            try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
        }
        var url = folder.appendingPathComponent(name)
        var number = 2
        while files.fileExists(atPath: url.path) {
            let ext = (name as NSString).pathExtension
            let stem = (name as NSString).deletingPathExtension
            url = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)")
            number += 1
        }
        try data.write(to: url, options: .withoutOverwriting)
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeEmailAttachment as String,
            kLSQuarantineAgentNameKey as String: "mail-client",
        ]
        try url.setResourceValues(values)
        if save || SafeFile.runs(name) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

/// The choices kept between runs. Demo and snapshot runs never touch them.
@MainActor
enum Preferences {
    static func load(into model: MailModel) {
        let defaults = UserDefaults.standard
        model.reading = ReadingMode(rawValue: defaults.string(forKey: "reading") ?? "") ?? .auto
        model.notifications = defaults.object(forKey: "notifications") as? Bool ?? true
        model.quoteReplies = defaults.object(forKey: "quoteReplies") as? Bool ?? true
        model.dockBadge = defaults.object(forKey: "dockBadge") as? Bool ?? true
        model.sidebarState = SidebarState(visible: !defaults.bool(forKey: "sidebarHidden"),
                                          closed: Set(defaults.stringArray(forKey: "sidebarClosed") ?? []))
        model.remoteImages = defaults.bool(forKey: "remoteImages")
        model.senderIcons = defaults.bool(forKey: "senderIcons")
        model.undoSeconds = defaults.object(forKey: "undoSeconds") as? Int ?? 10
        model.afterArchive = AfterArchive(rawValue: defaults.string(forKey: "afterArchive") ?? "") ?? .next
        model.defaultSender = defaults.string(forKey: "defaultSender")
        model.swipeRight = SwipeAction(rawValue: defaults.string(forKey: "swipeRight") ?? "") ?? .archive
        model.swipeLeft = SwipeAction(rawValue: defaults.string(forKey: "swipeLeft") ?? "") ?? .snooze
    }

    static func save(_ model: MailModel) {
        let defaults = UserDefaults.standard
        defaults.set(model.quoteReplies, forKey: "quoteReplies")
        defaults.set(model.dockBadge, forKey: "dockBadge")
        defaults.set(model.remoteImages, forKey: "remoteImages")
        defaults.set(model.senderIcons, forKey: "senderIcons")
        defaults.set(model.undoSeconds, forKey: "undoSeconds")
        defaults.set(model.afterArchive.rawValue, forKey: "afterArchive")
        defaults.set(model.defaultSender, forKey: "defaultSender")
        defaults.set(model.swipeRight.rawValue, forKey: "swipeRight")
        defaults.set(model.swipeLeft.rawValue, forKey: "swipeLeft")
    }

    static func save(_ sidebar: SidebarState) {
        UserDefaults.standard.set(!sidebar.visible, forKey: "sidebarHidden")
        UserDefaults.standard.set(sidebar.closed.sorted(), forKey: "sidebarClosed")
    }
}
