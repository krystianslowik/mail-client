import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct MenuTests {
    private func model() throws -> MailModel {
        let now = Date()
        let model = MailModel(store: try DemoMail.store(now: now), now: { now })
        model.reload()
        return model
    }

    @Test func messageCommandsFollowTheSelection() throws {
        let model = try model()
        let selection: [MenuCommand] = [.reply, .replyAll, .forward, .archive, .snooze, .labels, .moveToFolder]
        #expect(selection.allSatisfy(model.isEnabled))
        model.toggleMark()
        #expect(model.isEnabled(.archive) && !model.isEnabled(.reply))
        model.clearMarks()
        model.showSettings()
        #expect(!selection.contains(where: model.isEnabled))
        model.closeSettings()
        model.compose()
        #expect(!selection.contains(where: model.isEnabled) && model.isEnabled(.newMessage))
        model.closeComposer()
        model.startSearch("qqqqqq")
        #expect(!selection.contains(where: model.isEnabled))
    }

    @Test func nothingWorksWithoutAnAccount() throws {
        let model = try model()
        for account in model.accounts { model.accountRemoved(account.id) }
        #expect(!model.isEnabled(.newMessage) && !model.isEnabled(.go(.sent)) && !model.isEnabled(.archive))
    }

    @Test func commandsRunAndShowWhereWeAre() throws {
        let model = try model()
        #expect(model.isChecked(.go(.inbox)) && !model.isChecked(.go(.sent)))
        model.run(.go(.sent))
        #expect(model.isChecked(.go(.sent)))
        model.run(.go(.inbox))
        DemoMail.splits(model)
        #expect(model.isChecked(.go(.inbox)))
        model.run(.moveToFolder)
        #expect(model.overlay == .folders)
        #expect(!model.isEnabled(.archive))
    }

    @Test func questionMarkOpensTheSheetAndKeepsWhatIsUnder() throws {
        let model = try model()
        model.showRules()
        model.newRule()
        #expect(model.handle(.character("?")))
        #expect(model.overlay == .shortcuts && model.overlayRows == model.shortcutRows)
        model.setOverlayQuery("archive")
        #expect(model.overlayRows.map(\.shortcut) == ["E"])
        model.choose(0)
        #expect(model.overlay == nil && model.editor != nil)
        model.closeEditor()
        #expect(!model.handle(.character("?"), typing: true))
    }

    @Test func theSheetOpensInAnEmptyList() throws {
        let model = try model()
        model.startSearch("qqqqqq")
        model.show(.shortcuts)
        #expect(model.overlay == .shortcuts)
        #expect(model.handle(.escape, typing: true))
        #expect(model.overlay == nil && model.search != nil)
    }

    @Test func badgeCountsUnreadUnlessTurnedOff() throws {
        let model = try model()
        #expect(model.badge == "\(model.totalUnread)" && model.totalUnread > 0)
        let before = model.totalUnread
        model.open(ThreadKey("praca", "t1"), byUser: false)
        model.markOpenRead(ThreadKey("praca", "t1"))
        #expect(model.badge == "\(before - 1)")
        var saved = 0
        model.onEffect = { if $0 == .savePreferences { saved += 1 } }
        model.setDockBadge(false)
        #expect(model.badge == nil && saved == 1)
    }

    @Test func sidebarStateComesBack() throws {
        let first = try model()
        first.toggleSidebar()
        first.toggleSection(.folder)
        let group = try #require(first.sidebarSections.flatMap(\.rows).first { $0.groupKey != nil })
        first.toggleGroup(group)
        let second = try model()
        second.sidebarState = first.sidebarState
        #expect(!second.sidebarVisible && second.sidebarSections == first.sidebarSections)
    }

    @Test func aClickedNotificationFindsAMovedThread() throws {
        let model = try model()
        let key = ThreadKey("praca", "t9") // In a folder, not in the inbox.
        model.reveal(key)
        #expect(model.mailbox == .named("Umowy") && model.cursor == key)
    }

    @Test func aClickedNotificationFindsAnArchivedThreadWithoutALabel() throws {
        let model = try model()
        try model.store.save("praca", Message(id: "gone", threadID: "gone", date: model.now().addingTimeInterval(-60),
                                              subject: "Archived", labelIDs: ["UNREAD"], bodyText: "x"))
        let key = ThreadKey("praca", "gone")
        model.reveal(key)
        model.reload()
        #expect(model.cursor == key && model.current?.unread == true)
        model.markOpenRead(key)
        #expect(model.cursor == key && model.current?.unread == false)
        model.move(1)
        model.reload()
        #expect(!model.threads.contains { $0.key == key })
    }

    @Test func aClickedNotificationFindsAThreadBelowTheLoadedRows() throws {
        let model = try model()
        for number in 0..<60 {
            try model.store.save("praca", Message(id: "n\(number)", threadID: "n\(number)",
                                                  date: model.now().addingTimeInterval(Double(-number)),
                                                  labelIDs: ["INBOX"], bodyText: "x"))
        }
        let key = ThreadKey("praca", "t8")
        model.reveal(key)
        model.reload()
        #expect(model.mailbox == .inbox && model.cursor == key)
        model.archive()
        #expect(model.cursor != key && !model.threads.contains { $0.key == key })
    }

    @Test func picturesOfHTMLMailShowWhatTheyAreFor() throws {
        let model = try model()
        DemoMail.written(model)
        #expect(!MailPage.isDesigned(DemoMail.writtenHTML))
        let written = try #require(model.messages.first)
        #expect(model.body(of: written) == .html(DemoMail.writtenHTML))
        DemoMail.invitation(model)
        let thread = try #require(model.current)
        #expect(model.avatar(thread).calendar)
        let invitation = try #require(model.messages.first)
        #expect(model.body(of: invitation) == .html(DemoMail.invitationHTML))
    }
}
