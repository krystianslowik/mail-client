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
    ]

    static func run(directory: String) async throws {
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Calendar.current.date(bySettingHour: 10, minute: 40, second: 0, of: Date()) ?? Date()
        for scenario in scenarios {
            let model = MailModel(store: try DemoMail.store(now: now), now: { now })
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
            controller.root.layoutSubtreeIfNeeded()
            try await png(of: controller, to: folder.appendingPathComponent("\(scenario.name).png"))
            controller.window.orderOut(nil)
            print("snapshot \(scenario.name)")
        }
    }

    private static func png(of controller: AppController, to url: URL) async throws {
        let root = controller.root
        guard let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
        root.cacheDisplay(in: root.bounds, to: bitmap)
        // cacheDisplay leaves web views blank; draw their own snapshots on top.
        for view in root.pane.htmlViews.values {
            guard let web = view.web, web.window != nil, controller.model.overlay == nil else { continue }
            let image = try await web.takeSnapshot(configuration: nil)
            let frame = web.convert(web.bounds, to: root)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            image.draw(in: NSRect(x: frame.minX, y: root.bounds.height - frame.maxY,
                                  width: frame.width, height: frame.height))
            NSGraphicsContext.restoreGraphicsState()
        }
        try bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }
}
