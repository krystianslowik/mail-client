import AppKit
import MailUI
import UniformTypeIdentifiers

/// Files and pictures on a pasteboard.
@MainActor
enum Attachables {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff]

    static func kind(_ board: NSPasteboard) -> Pasted {
        let types = board.types ?? []
        return Pasted(files: types.contains(.fileURL), text: types.contains(.string),
                      image: types.contains(.png) || types.contains(.tiff))
    }

    /// Only drags from other apps: a link dragged out of a mail must not attach a file of this Mac.
    static func accepts(_ drag: any NSDraggingInfo) -> Bool {
        drag.draggingSource == nil && kind(drag.draggingPasteboard) != .text
    }

    static func add(_ board: NSPasteboard, to model: MailModel) {
        switch kind(board) {
        case .files:
            let found = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
            // Finder may hand over a reference URL, whose last part is no file name.
            add((found ?? []).map { ($0 as NSURL).filePathURL ?? $0 }, to: model)
        case .image:
            if let png = board.data(forType: .png) {
                model.attach(png: png)
            } else if let tiff = board.data(forType: .tiff),
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                model.attach(png: png)
            }
        case .text:
            break
        }
    }

    static func add(_ files: [URL], to model: MailModel) {
        model.attach(files: files) { url in
            UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        }
    }
}

/// The body of a message. A text view takes drags and pastes itself, so it hands files on.
final class ComposerTextView: NSTextView {
    weak var model: MailModel?

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + Attachables.types }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        Attachables.accepts(sender) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        Attachables.accepts(sender) ? .copy : super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        Attachables.accepts(sender) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard Attachables.accepts(sender), let model else { return super.performDragOperation(sender) }
        Attachables.add(sender.draggingPasteboard, to: model)
        return true
    }

    override func paste(_ sender: Any?) {
        guard Attachables.kind(.general) != .text, let model else { return super.paste(sender) }
        Attachables.add(.general, to: model)
    }

    // Plain text views turn Paste off for a clipboard with no text.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.paste(_:)) && Attachables.kind(.general) != .text { return true }
        return super.validateUserInterfaceItem(item)
    }
}
