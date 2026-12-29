import Foundation
import MailCore

/// What a paste or a drop should do. Text stays text; a file or a lone picture is attached.
public enum Pasted: Equatable, Sendable {
    case files, image, text

    public init(files: Bool, text: Bool, image: Bool) {
        // A copied file also carries its name as text, and copied text may carry a picture of itself.
        self = files ? .files : !text && image ? .image : .text
    }
}

extension MailModel {
    /// Files picked, dropped or pasted. `mimeType` is the system's knowledge of file types.
    public func attach(files: [URL], mimeType: (URL) -> String) {
        var problem: String?
        for url in files {
            let file = url.resolvingSymlinksInPath()
            // Looked at before reading, so a huge file is not loaded just to be refused.
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isDirectoryKey])
            if values?.isDirectory == true {
                problem = text.noFolders
            } else if values?.isRegularFile != true {
                problem = text.cannotRead(url.lastPathComponent)
            } else if (values?.fileSize ?? 0) > MailStore.attachmentLimit {
                problem = text.tooLarge
            } else if let data = try? Data(contentsOf: file) {
                attach(filename: url.lastPathComponent, mimeType: mimeType(url), data: data)
                // A later file that fits must not hide that an earlier one did not.
                problem = composer?.problem ?? problem
            } else {
                problem = text.cannotRead(url.lastPathComponent)
            }
        }
        if let problem, composer != nil {
            composer?.problem = problem
            onChange()
        }
    }

    /// A picture from the clipboard has no name of its own.
    public func attach(png: Data) {
        guard let composer else { return }
        let taken = Set(composer.draft.files.map(\.filename))
        var name = "\(text.pastedImage).png", number = 2
        while taken.contains(name) {
            name = "\(text.pastedImage) \(number).png"
            number += 1
        }
        attach(filename: name, mimeType: "image/png", data: png)
    }
}
