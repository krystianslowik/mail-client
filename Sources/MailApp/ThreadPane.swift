import AppKit
import MailCore
import MailUI

final class ThreadPaneView: NSView {
    private struct Signature: Equatable {
        var thread: ThreadSummary?
        var bundle: ThreadSummary?
        var items: [ThreadItem]
        var images: Set<String>
        var problem: String?
        var folders: [String]
        var labels: [String]
        var marked: Int
        var compact: Bool
        var narrow: Bool
        var inset: CGFloat
        var language: Language
        var reading: ReadingMode
        var views: [String: Bool]
        var writing: Bool
        var explains: Bool
        var hasDraft: Bool
        var remoteImages: Bool
        var review: ReviewItem?
        var scheduled: Draft?
        var followUp: FollowUp?
        var end: LooseEnd?
        var proposal = false
        var company: CompanyPage?
        var brief: Brief?
        var briefs = false
        var snoozed: Bool
        var bin: Mailbox?
        var writingList: Bool
        var icons: Bool
        var photos: [String: PhotoState]
        var summary: Summary?
        var silent: Bool
        var summarizes: Bool
        var pictures: Set<String>
        var invitations: Set<String>
        var quotes: Set<String>
        var originals: Set<String>
        var offer: UnsubscribeOffer?
        var asksUnsubscribe: Bool
    }

    let model: MailModel
    private let toolbar = Canvas()
    private let scroller = Scroller()
    let composer: ComposerView
    private var toolbarLeft: [NSView] = []
    private var toolbarRight: [NSView] = []
    private var fittedWidth: CGFloat = 0
    private var signature: Signature?
    var note: (domain: String, editor: SignatureEditor, typing: Bool)?
    private var showImages: Set<String> = []
    /// Messages switched by hand to HTML (true) or text (false).
    private var chosenViews: [String: Bool] = [:]
    /// Messages whose quoted history was asked for.
    private var openQuotes: Set<String> = []
    /// Invitations whose mail was asked for under the card.
    private var openOriginals: Set<String> = []
    private(set) var htmlViews: [String: HTMLView] = [:]
    var compact = false
    /// Too little room for key caps; the shortcuts are listed in ⌘K.
    var narrow = false
    var leadingInset: CGFloat = 0
    var onLink: (URL) -> Void = { _ in }
    /// The window is closed: no web view is kept, and none is made until it opens again.
    var suspended = false {
        didSet {
            guard suspended else { return }
            htmlViews.values.forEach { $0.setNearScreen(false) }
            htmlViews = [:]
            scroller.column.removeAll()
            signature = nil
        }
    }

    var toolbarControls: [NSView] { toolbarLeft + toolbarRight }

    override var isFlipped: Bool { true }

    init(model: MailModel) {
        self.model = model
        composer = ComposerView(model: model, inline: true)
        super.init(frame: .zero)
        addSubview(toolbar)
        addSubview(scroller)
        addSubview(composer)
        toolbar.painter = { bounds in
            Theme.line.setFill()
            NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
        }
        scroller.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(loadVisibleMail),
                                               name: NSView.boundsDidChangeNotification, object: scroller.contentView)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        toolbar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 56)
        // A reply takes the lower part; the thread stays readable above it.
        let reply = composer.isHidden ? 0 : min(360, max(240, bounds.height * 0.46))
        scroller.frame = NSRect(x: 0, y: 56, width: bounds.width, height: max(0, bounds.height - 56 - reply))
        composer.frame = NSRect(x: 0, y: bounds.height - reply, width: bounds.width, height: reply)
        // What fits depends on the width, which changes without the model changing.
        if bounds.width != fittedWidth {
            fittedWidth = bounds.width
            updateToolbar(model.current)
        }
        var x = leadingInset + 16
        for view in toolbarLeft {
            view.frame.origin = NSPoint(x: x, y: 14)
            x += view.frame.width + 6
        }
        var right = bounds.width - 16
        for view in toolbarRight.reversed() {
            right -= view.frame.width
            view.frame.origin = NSPoint(x: right, y: 14)
            right -= 6
        }
    }

    func update() {
        guard !suspended else { return }
        let thread = model.current
        let next = Signature(
            thread: thread, bundle: model.shownBundle, items: model.threadItems, images: showImages,
            problem: model.problem, folders: thread.map(model.folders) ?? [], labels: thread.map(model.labelNames) ?? [],
            marked: model.marked.count, compact: compact, narrow: narrow, inset: leadingInset,
            language: model.language, reading: model.reading, views: chosenViews,
            writing: model.composer != nil, explains: !model.history.isEmpty, hasDraft: model.currentDraft != nil, remoteImages: model.remoteImages,
            review: model.currentReview, scheduled: model.scheduled, followUp: model.currentFollowUp, end: model.currentEnd, proposal: model.cursor.map(model.hasProposal) ?? false, company: model.showsCompany ? model.companyPage : nil,
            brief: model.showsCompany ? model.brief : nil, briefs: model.showsCompany && model.canBrief, snoozed: model.mailbox == .snoozed,
            bin: model.bin, writingList: model.listsWriting,
            icons: model.senderIcons, photos: model.photos, summary: model.summary, silent: model.workerSilent, summarizes: model.canSummarize,
            pictures: model.picturesReady, invitations: model.invitationsReady, quotes: openQuotes,
            originals: openOriginals,
            offer: model.unsubscribeOffer, asksUnsubscribe: model.asksUnsubscribe)
        let opening = composer.isHidden
        composer.update()
        // The message being answered stays in sight above the reply.
        if opening && !composer.isHidden {
            DispatchQueue.main.async { [weak self] in
                self?.layoutSubtreeIfNeeded()
                self?.scroller.scrollToBottom()
            }
        }
        needsLayout = true
        guard next != signature else { return }
        let sameThread = next.thread?.key == signature?.thread?.key && next.company?.domain == signature?.company?.domain
        signature = next
        if !sameThread {
            showImages = []
            chosenViews = [:]
            openQuotes = []
            openOriginals = []
            htmlViews = [:]
        }
        updateToolbar(thread)
        updateContent(next)
        if !sameThread { scroller.scrollToTop() }
        needsLayout = true
    }

    /// Key hints go first when the buttons do not fit side by side, then the words.
    private func updateToolbar(_ thread: ThreadSummary?) {
        func overflows() -> Bool {
            (toolbarLeft + toolbarRight).reduce(leadingInset + 32) { $0 + $1.frame.width + 6 } > bounds.width
        }
        buildToolbar(thread, keys: !narrow)
        if !narrow && overflows() { buildToolbar(thread, keys: false) }
        if overflows() { buildToolbar(thread, keys: false, words: false) }
    }

    private func buildToolbar(_ thread: ThreadSummary?, keys: Bool, words: Bool = true) {
        (toolbarLeft + toolbarRight).forEach { $0.removeFromSuperview() }
        toolbarLeft = []
        toolbarRight = []
        guard thread != nil else { return }
        func button(_ title: String, key: String? = nil, symbol: String, action: @escaping () -> Void) -> Fixed {
            words ? Buttons.make(title, key: keys ? key : nil, symbol: symbol, action: action)
                : Buttons.icon(symbol, label: title, action: action)
        }
        if compact && model.marked.isEmpty {
            toolbarLeft.append(Buttons.make(model.text.list, key: keys ? "Esc" : nil, symbol: "chevron.left", kind: .quiet) { [model] in
                model.back()
            })
        }
        if let bin = model.bin {
            let title = bin == .spam ? model.text.notSpam : model.text.restore
            toolbarLeft.append(button(title, key: "E", symbol: "tray.and.arrow.down") { [model] in
                model.restore()
            })
            if bin == .spam {
                toolbarLeft.append(button(model.text.trashAction, key: "#", symbol: "trash") { [model] in
                    model.trash()
                })
            }
            toolbarRight.append(Buttons.icon("envelope.badge", label: "\(model.text.readToggle) (U)") { [model] in
                model.toggleRead()
            })
            if model.marked.isEmpty && model.canOpenOnWeb {
                toolbarRight.append(Buttons.icon("arrow.up.forward", label: model.text.openInGmail) { [model] in
                    model.openInGmail()
                })
            }
            (toolbarLeft + toolbarRight).forEach { toolbar.addSubview($0) }
            return
        }
        if model.targetsCan(.archive) {
            toolbarLeft.append(button(model.text.archive, key: "E", symbol: "archivebox") { [model] in
                model.archive()
            })
        }
        if model.mailbox == .snoozed {
            toolbarLeft.append(button(model.text.bringBack, symbol: "tray.and.arrow.down") { [model] in
                model.bringBack()
            })
        }
        toolbarLeft.append(button(model.text.folder, key: "V", symbol: "folder") { [model] in
            model.show(.folders)
        })
        toolbarLeft.append(button(model.text.labels, key: "L", symbol: "tag") { [model] in
            model.show(.labels)
        })
        if !model.listsWriting {
            toolbarLeft.append(Buttons.icon("trash", label: "\(model.text.trashAction) (#)") { [model] in
                model.trash()
            })
            let anchor = WeakView()
            let more = Buttons.icon("ellipsis", label: model.text.moreActions) { [weak self] in
                if let view = anchor.view { self?.showMore(from: view) }
            }
            anchor.view = more
            toolbarLeft.append(more)
        }
        // A rare action: a small dimmed icon, not the heavy button of the window.
        if model.marked.isEmpty && !model.history.isEmpty {
            let box = WeakView()
            let why = Buttons.icon("questionmark", label: model.text.whyTitle) { [model] in
                if let anchor = box.view { Why.show(model, from: anchor) }
            }
            box.view = why
            toolbarRight.append(why)
        }
        if model.marked.isEmpty && model.canOpenOnWeb {
            toolbarRight.append(Buttons.icon("arrow.up.forward", label: model.text.openInGmail) { [model] in
                model.openInGmail()
            })
        }
        if model.canSummarize {
            // An icon: with a word it does not fit beside the other actions.
            toolbarRight.append(Buttons.icon("text.alignleft", label: model.text.summarize) { [model] in
                model.summarize()
            })
        }
        toolbarRight.append(button(model.text.snooze, key: "H", symbol: "clock") { [model] in
            model.showSnooze()
        })
        (toolbarLeft + toolbarRight).forEach { toolbar.addSubview($0) }
    }

    private func showMore(from anchor: NSView) {
        let menu = NSMenu()
        var entries: [(String, String, () -> Void)] = [
            (model.targetsUnread ? model.text.markRead : model.text.markUnread, "U", { [model] in model.toggleRead() }),
        ]
        if model.targetsCan(.star) {
            entries.insert((model.targetsStarred ? model.text.unstar : model.text.star, "*",
                            { [model] in model.toggleStar() }), at: 0)
        }
        if model.targetsCan(.spam) {
            entries.append((model.text.reportSpam, "!", { [model] in model.reportSpam() }))
        }
        for (title, key, action) in entries {
            menu.addItem(ClosureMenuItem("\(title)  (\(key))", handler: action))
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.isFlipped ? anchor.bounds.height + 4 : -4), in: anchor)
    }

    private func updateContent(_ state: Signature) {
        let column = scroller.column
        // Taking the view out ends its editing, so it is noted before.
        if let editor = note?.editor {
            let typing = editor.window?.firstResponder === editor.textView
            note?.typing = typing
        }
        column.removeAll()
        column.maxContentWidth = 680
        column.insets = NSEdgeInsets(top: compact ? 20 : 32, left: compact ? 20 : 40, bottom: 80, right: compact ? 20 : 40)

        if state.marked > 0 {
            column.add(Paragraph.make(model.text.selected(state.marked), size: 24, weight: .semibold), gap: 120)
            column.add(Paragraph.keyed(model.text.selectedHelp, size: 13), gap: 10)
        } else if let thread = state.thread {
            column.add(Paragraph.make(thread.subject.isEmpty ? model.text.noSubject : thread.subject, size: 20, weight: .semibold))
            column.add(Paragraph.make(model.threadMeta, size: 12, color: Theme.ink2), gap: 8)
            if let offer = state.offer {
                if state.asksUnsubscribe {
                    column.add(unsubscribeCard(offer), gap: 8)
                } else {
                    column.add(unsubscribeRow(), gap: 8)
                }
            }
            if !state.labels.isEmpty { column.add(chips(state.labels, folders: state.folders), gap: 10) }
            if state.folders.count > 1 {
                column.add(note(model.text.inManyFolders(state.folders.count)), gap: 10)
            }
            if let problem = state.problem { column.add(note(problem), gap: 10) }
            if let review = state.review { column.add(reviewCard(review), gap: 16) }
            if let scheduled = state.scheduled { column.add(scheduledCard(scheduled), gap: 16) }
            if let wait = state.followUp, !state.writing { column.add(followUpCard(wait), gap: 16) }
            if let end = state.end, !state.writing { column.add(endCard(end), gap: 16) }
            if let summary = state.summary { column.add(summaryCard(summary), gap: 16) }
            var gap: CGFloat = 20
            for item in state.items {
                switch item {
                case .gap(let count):
                    column.add(gapRow(count), gap: gap)
                case .message(let message, let expanded):
                    add(message, expanded: expanded, to: column, thread: thread, gap: gap)
                }
                gap = 0
            }
            if !state.writing && !state.items.isEmpty { column.add(answerRow(hasDraft: state.hasDraft), gap: 4) }
        } else if let page = state.company {
            if let problem = state.problem { column.add(note(problem)) }
            add(page, to: column)
        } else if let bundle = state.bundle {
            column.add(Paragraph.make(model.sender(bundle), size: 20, weight: .semibold))
            column.add(Paragraph.make(model.text.bundleCount(bundle.messageCount), size: 12, color: Theme.ink2), gap: 8)
            column.add(Paragraph.keyed(model.text.bundleHelp, size: 13), gap: 16)
        } else {
            column.add(Paragraph.make(model.emptyText, size: 24, weight: .semibold), gap: 120)
            if let problem = state.problem { column.add(note(problem), gap: 10) }
        }
        // For this pass only: a page opened later does not take the keyboard.
        note?.typing = false
        scroller.relayout()
        loadVisibleMail()
    }

    /// Gives web views to messages within one screen of the visible part and takes the others back.
    @objc private func loadVisibleMail() {
        guard !htmlViews.isEmpty else { return }
        scroller.column.layoutSubtreeIfNeeded()
        let visible = scroller.contentView.bounds
        let near = visible.insetBy(dx: 0, dy: -visible.height)
        for view in htmlViews.values where view.window != nil {
            view.setNearScreen(near.intersects(view.convert(view.bounds, to: scroller.column)))
        }
    }

    private func note(_ text: String) -> Paragraph {
        Paragraph.make(text, size: 13, weight: .semibold)
    }

    private func chips(_ names: [String], folders: [String]) -> Fixed {
        Fixed.drawing(22) { _ in
            var x: CGFloat = 0
            for name in names {
                let folder = folders.contains(name)
                let width = Draw.width(name, Theme.font(12, .medium)) + (folder ? 34 : 18)
                let box = NSRect(x: x, y: 0, width: width, height: 22)
                Draw.box(box, radius: 7, fill: Theme.f1)
                if folder { Draw.symbol("folder", in: NSRect(x: x + 7, y: 0, width: 14, height: 22), size: 10, color: Theme.ink2) }
                Draw.text(name, in: NSRect(x: x + (folder ? 25 : 9), y: 0, width: width, height: 22),
                          font: Theme.font(12, .medium), color: Theme.ink)
                x += width + 6
            }
        }
    }

    private func gapRow(_ count: Int) -> Fixed {
        let title = model.text.earlierMessages(count)
        return Fixed.make(44, label: title, action: { [model] in model.revealGap() }) { bounds in
            Theme.line.setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
            let width = Draw.width(title, Theme.font(12, .semibold)) + 24
            let box = NSRect(x: bounds.midX - width / 2, y: 8, width: width, height: 28)
            Draw.box(box, radius: 8, fill: Theme.f1)
            Draw.text(title, in: box, font: Theme.font(12, .semibold), color: Theme.ink, align: .center)
        }
    }

    private func add(_ message: Message, expanded: Bool, to column: Column, thread: ThreadSummary, gap: CGFloat) {
        let name = model.senderName(message, accountID: thread.accountID)
        let draft = message.labelIDs.contains("DRAFT")
        let face = model.avatar(message, accountID: thread.accountID)
        let second = expanded ? model.recipients(message, accountID: thread.accountID) : message.snippet
        let time = model.time(message.date)
        let address = expanded ? model.senderAddress(message, accountID: thread.accountID) : nil
        let title = draft ? "\(name) · \(model.text.draft)" : name
        let starred = message.labelIDs.contains("STARRED")
        let label = [title, address, starred ? model.text.starredTitle : nil].compactMap { $0 }.joined(separator: ", ")
        let header = Fixed.make(62, label: label, action: { [model] in model.toggleMessage(message.id) }) { bounds in
            Theme.line.setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
            let avatar = NSRect(x: 0, y: 15, width: 32, height: 32)
            Draw.avatar(face, in: avatar)
            let timeWidth = Draw.width(time, Theme.font(12))
            Draw.text(time, in: NSRect(x: bounds.width - timeWidth, y: 13, width: timeWidth, height: 18),
                      font: Theme.font(12), color: Theme.ink2)
            if starred {
                Draw.symbol("star.fill", in: NSRect(x: bounds.width - timeWidth - 18, y: 13, width: 12, height: 18),
                            size: 10, color: Theme.star)
            }
            Draw.text(title, in: NSRect(x: 44, y: 13, width: bounds.width - timeWidth - (starred ? 74 : 56), height: 18),
                      font: Theme.font(13, .semibold), color: Theme.ink)
            let taken = Draw.width(title, Theme.font(13, .semibold)) + 8, room = bounds.width - timeWidth - (starred ? 74 : 56) - taken
            if let address, room > 60 {
                Draw.text(address, in: NSRect(x: 44 + taken, y: 13, width: room, height: 18), font: Theme.font(12), color: Theme.ink2)
            }
            Draw.text(second, in: NSRect(x: 44, y: 33, width: bounds.width - 44, height: 17),
                      font: Theme.font(expanded ? 12 : 13), color: Theme.ink2)
        }
        header.onRightClick = { [model] in model.showMenu(message: message.id) }
        column.add(header, gap: gap)
        guard expanded else { return }

        let body = Column()
        var content = model.body(of: message, asHTML: chosenViews[message.id])
        // Without the content rules no HTML is rendered.
        if case .html = content, !HTMLView.isAvailable { content = .text(message.bodyText ?? "") }
        var isHTML = false
        if case .html = content { isHTML = true }
        // Designed or written is decided by the whole mail, not by what is left of it.
        var designed = false
        if case .html(let html) = content { designed = MailModel.isDesigned(html, of: message) && !MailModel.isDocsNotice(message) }
        let unquoted = model.unquoted(content, of: message)
        let quoteOpen = openQuotes.contains(message.id)
        if let unquoted, !quoteOpen { content = unquoted }
        // Designed mail gets the full column width; written mail lines up under the name.
        var hidden: Set<String> = []
        body.insets = NSEdgeInsets(top: 2, left: designed ? 0 : 44, bottom: 20, right: 0)
        // Lined up under the name, also above a mail that takes the full width.
        let invitation = model.invitation(message)
        if let invitation {
            body.add(invitationCard(invitation, indent: designed ? 44 : 0), gap: 4)
        }
        let fold = invitation.flatMap { model.invitationFold($0, of: message) }
        let folded = fold != nil && !openOriginals.contains(message.id)
        if folded {
            // Pictures of the folded mail are still no attachments.
            hidden = Set(InlineImages.wanted(message.bodyHTML ?? "", message.attachments).map(\.partID))
            if let note = fold?.note { body.add(Paragraph.make(note, size: 15, lineSpacing: 5), gap: 4) }
        } else {
            switch content {
            case .html(let html):
                let images = model.loadsImages || showImages.contains(message.id)
                let page = model.withPictures(html, of: message, whole: message.bodyHTML)
                hidden = page.hidden
                let cacheKey = "\(message.id)|\(images)|\(model.picturesReady.contains(message.id))|\(message.attachments.count)|\(quoteOpen)"
                let view = htmlViews[cacheKey] ?? htmlView(page.html, designed: designed, images: images, replacing: message.id)
                view.onHeight = { [weak self] in
                    self?.scroller.column.needsLayout = true
                    self?.scroller.column.subviews.forEach { $0.needsLayout = true }
                    self?.scroller.relayout()
                    self?.loadVisibleMail()
                }
                view.onLink = onLink
                htmlViews[cacheKey] = view
                body.add(view)
                if !images && MailPage.hasRemoteImages(html) {
                    body.add(imagesRow(message.id), gap: 10)
                }
            case .text(let text):
                body.add(Paragraph.mail(text.trimmingCharacters(in: .whitespacesAndNewlines)) { [weak self] in self?.onLink($0) })
            case .loading:
                body.add(Paragraph.make(model.text.loadingBody, size: 13, color: Theme.ink2))
            }
            if unquoted != nil { body.add(quoteSwitch(message.id, open: quoteOpen), gap: 8) }
            if !(message.bodyHTML ?? "").isEmpty && HTMLView.isAvailable {
                body.add(viewSwitch(message.id, toHTML: !isHTML), gap: 8)
            }
        }
        if fold != nil { body.add(originalSwitch(message.id, open: !folded), gap: 8) }
        for attachment in message.attachments where !hidden.contains(attachment.partID) { body.add(chip(attachment, of: message.id), gap: 12) }
        if draft {
            let row = Fixed.make(28)
            let edit = Buttons.make(model.text.editDraft, symbol: "square.and.pencil") { [model] in
                model.editRemoteDraft(message.id)
            }
            row.addSubview(edit)
            body.add(row, gap: 12)
        }
        column.add(body)
    }

    /// A new view of a message; the ones it replaces are dropped.
    private func htmlView(_ html: String, designed: Bool, images: Bool, replacing id: String) -> HTMLView {
        let view = HTMLView(html: html, designed: designed, images: images)
        for (key, old) in htmlViews where key.hasPrefix(id + "|") {
            view.contentHeight = old.contentHeight
            old.setNearScreen(false)
            htmlViews[key] = nil
        }
        return view
    }

    private func answerRow(hasDraft: Bool) -> Flow {
        var buttons: [Fixed] = []
        if hasDraft {
            buttons.append(Buttons.make(model.text.editDraft, key: narrow ? nil : "R", symbol: "square.and.pencil") { [model] in
                model.reply()
            })
        } else {
            buttons.append(Buttons.make(model.text.reply, key: narrow ? nil : "R", symbol: "arrowshape.turn.up.left") { [model] in
                model.reply()
            })
            buttons.append(Buttons.make(model.text.replyAll, key: narrow ? nil : "A", symbol: "arrowshape.turn.up.left.2") { [model] in
                model.replyAll()
            })
        }
        buttons.append(Buttons.make(model.text.forward, key: narrow ? nil : "F", symbol: "arrowshape.turn.up.right") { [model] in
            model.forward()
        })
        return Flow(buttons)
    }

    /// Small and dimmed: the other view of this one message.
    private func viewSwitch(_ id: String, toHTML: Bool) -> Fixed {
        textSwitch(toHTML ? model.text.viewOriginal : model.text.viewAsText) { [weak self] in
            self?.chosenViews[id] = toHTML
            self?.update()
        }
    }

    /// The mail an invitation came in, which the card stands for.
    private func originalSwitch(_ id: String, open: Bool) -> Fixed {
        textSwitch(open ? model.text.hideInviteMail : model.text.showInviteMail) { [weak self] in
            if open { self?.openOriginals.remove(id) } else { self?.openOriginals.insert(id) }
            self?.update()
        }
    }

    private func textSwitch(_ title: String, action: @escaping () -> Void) -> Fixed {
        let width = Draw.width(title, Theme.font(11)) + 2
        let row = Fixed.make(18)
        let button = Canvas(label: title, action: action) { bounds in
            Draw.text(title, in: bounds, font: Theme.font(11), color: Theme.ink2)
        }
        button.frame = NSRect(x: 0, y: 0, width: width, height: 18)
        row.addSubview(button)
        return row
    }

    /// Quiet until asked for.
    private func unsubscribeRow() -> Fixed {
        let row = Fixed.make(28)
        row.addSubview(Buttons.make(model.text.unsubscribe, kind: .quiet) { [model] in model.askUnsubscribe() })
        return row
    }

    private func unsubscribeCard(_ offer: UnsubscribeOffer) -> any Sizing {
        let column = Column()
        column.insets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        column.add(Paragraph.make(model.text.unsubscribeQuestion(offer.sender), size: 13, weight: .semibold))
        column.add(Paragraph.make(model.text.unsubscribeVia(offer.target), size: 13, color: Theme.ink2), gap: 6)
        column.add(Flow([
            Buttons.make(model.text.unsubscribe) { [model] in model.confirmUnsubscribe() },
            Buttons.make(model.text.keepSubscription, kind: .quiet) { [model] in model.cancelUnsubscribe() },
        ]), gap: 12)
        return Boxed(column)
    }

    private func quoteSwitch(_ id: String, open: Bool) -> Fixed {
        let row = Fixed.make(18)
        let button = Canvas(label: open ? model.text.hideQuoted : model.text.showQuoted, action: { [weak self] in
            if open { self?.openQuotes.remove(id) } else { self?.openQuotes.insert(id) }
            self?.update()
        }) { bounds in
            Draw.box(bounds, radius: 6, fill: Theme.f1)
            Draw.text("…", in: bounds, font: Theme.font(12, .semibold), color: Theme.ink2, align: .center)
        }
        button.frame = NSRect(x: 0, y: 0, width: 30, height: 18)
        row.addSubview(button)
        return row
    }

    private func imagesRow(_ id: String) -> Fixed {
        let row = Fixed.make(28)
        let text = model.text.imagesBlocked
        row.painter = { bounds in
            Draw.text(text, in: bounds, font: Theme.font(12), color: Theme.ink2)
        }
        let button = Buttons.make(model.text.showImages, kind: .quiet) { [weak self] in
            self?.showImages.insert(id)
            self?.update()
        }
        button.frame.origin = NSPoint(x: Draw.width(text, Theme.font(12)) + 6, y: 0)
        row.addSubview(button)
        return row
    }

    private func chip(_ attachment: Attachment, of messageID: String) -> Fixed {
        let size = ByteCountFormatter.string(fromByteCount: Int64(attachment.size), countStyle: .file)
        let name = SafeFile.name(attachment.filename), font = Theme.font(13)
        let nameWidth = min(Draw.width(name, font), 360)
        let row = Fixed.make(40)
        let chip = Canvas(label: "\(model.text.open): \(name)", action: { [model] in
            model.openAttachment(attachment, of: messageID)
        }) { box in
            Draw.box(box, radius: 12, fill: Theme.f0)
            Draw.symbol("paperclip", in: NSRect(x: 12, y: 0, width: 16, height: 40), size: 12, color: Theme.ink)
            Draw.text(name, in: NSRect(x: 36, y: 0, width: nameWidth, height: 40), font: font, color: Theme.ink)
            Draw.text(size, in: NSRect(x: 46 + nameWidth, y: 0, width: 100, height: 40), font: Theme.font(12), color: Theme.ink2)
        }
        chip.frame = NSRect(x: 0, y: 0, width: nameWidth + Draw.width(size, Theme.font(12)) + 62, height: 40)
        chip.contextMenu = { [weak self] in
            guard let self else { return nil }
            let menu = NSMenu()
            for (title, save) in [(model.text.open, false), (model.text.saveToDownloads, true)] {
                let item = NSMenuItem(title: title, action: #selector(chooseAttachment(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = AttachmentChoice(attachment: attachment, messageID: messageID, save: save)
                menu.addItem(item)
            }
            return menu
        }
        row.addSubview(chip)
        return row
    }

    @objc private func chooseAttachment(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? AttachmentChoice else { return }
        model.openAttachment(choice.attachment, of: choice.messageID, save: choice.save)
    }
}

private struct AttachmentChoice {
    var attachment: Attachment
    var messageID: String
    var save: Bool
}

/// Lets a button's own action reach the button without keeping it alive.
private final class WeakView {
    weak var view: NSView?
}
