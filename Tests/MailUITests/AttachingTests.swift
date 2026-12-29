import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct AttachingTests {
    @Test func pasteKeepsTextAndTakesFilesAndLonePictures() {
        #expect(Pasted(files: true, text: true, image: true) == .files)
        #expect(Pasted(files: false, text: true, image: true) == .text)
        #expect(Pasted(files: false, text: false, image: true) == .image)
        #expect(Pasted(files: false, text: false, image: false) == .text)
    }

    @Test func filesAreAttachedAndRefusalsStayVisible() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.txt"), huge = folder.appendingPathComponent("huge.bin")
        try Data("abc".utf8).write(to: file)
        try Data(count: MailStore.attachmentLimit + 1).write(to: huge)

        let h = try Harness()
        h.press("c")
        h.model.attach(files: [huge, file]) { _ in "text/plain" }
        #expect(h.model.composer?.draft.files.map(\.filename) == ["a.txt"])
        #expect(h.model.composer?.problem == h.model.text.tooLarge)
        h.model.attach(files: [folder]) { _ in "text/plain" }
        #expect(h.model.composer?.problem == h.model.text.noFolders)
        h.model.attach(png: Data([1]))
        h.model.attach(png: Data([2]))
        #expect(h.model.composer?.draft.files.map(\.filename) == ["a.txt", "obraz.png", "obraz 2.png"])
    }
}
