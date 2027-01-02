import Foundation
import MailCore

public enum Key: Equatable, Sendable {
    case character(Character)
    case up, down, left, right, enter, escape
}

/// Sections that have something working in them; the others arrive with their features.
public enum SettingsSection: CaseIterable, Sendable {
    case general, accounts, tidy, labels, reading, writing, snippets, ai, worker, data, shortcuts
}

/// Signing in, as far as the window shows it.
public enum LoginState: Equatable, Sendable {
    case idle, waiting
    case failed(String)
}

public enum Overlay: Equatable, Sendable {
    case commands, folders, labels, snooze, sendLater, followUp, aiDraft, shortcuts, snippetName, sendCheck, renameLabel, deleteLabel, sender, account
}

/// Work the model cannot do itself: network, timers, other apps.
public enum Effect: Equatable, Sendable {
    case loadBodies(accountID: String, messageIDs: [String])
    /// Call `markOpenRead` after one second.
    case markReadLater(ThreadKey)
    case sync
    case addAccount
    /// Signs in with Microsoft; the address is filled in when an account asks to sign in again.
    case addMicrosoftAccount(email: String?)
    /// The IMAP form; with an id, to sign that account in again.
    case addIMAP(String?)
    /// Remember it and rebuild what holds text outside the window.
    case saveLanguage(Language)
    case saveReading(ReadingMode)
    /// Create the label in Gmail for these accounts, then call `apply(name:)`.
    /// `keys`: the threads it is meant for, whatever is open when the server has answered.
    case createLabel(name: String, kind: LabelKind, accountIDs: [String], keys: [ThreadKey] = [], apply: Bool = true)
    case removeAccount(String)
    /// Ask for the directory permission, then call `setPhotos`.
    case enablePhotos(accountID: String)
    /// Forget the permission and the pictures.
    case disablePhotos(accountID: String)
    case rebuild
    case revealData
    case savePreferences
    /// Sync again at this time: a message waits to be sent.
    case cancelLogin
    case copy(String)
    case sendDue(Date)
    /// Download an attachment, then open it or put it in Downloads.
    case openAttachment(accountID: String, messageID: String, Attachment, save: Bool)
    case saveNotifications(Bool)
    /// Fetch a draft written elsewhere, then call `imported`.
    case importDraft(accountID: String, messageID: String)
    /// Fetch the attachments of a forwarded message into the draft, then call `draftFilesChanged`.
    case copyAttachments(draftID: String, accountID: String, messageID: String)
    case open(URL)
    /// Fetch pictures shown inside a mail, then call `imagesLoaded` with what came.
    case loadImages(accountID: String, messageID: String, [Attachment])
    /// Fetch the calendar part of an invitation, then call `invitationLoaded`.
    case loadInvitation(accountID: String, messageID: String, Attachment)
    /// Ask whether the list takes a one-click POST, then call `leave`.
    case checkUnsubscribe(accountID: String, messageID: String, UnsubscribeLinks)
    /// POST to the list, then call `unsubscribed`.
    case unsubscribe(URL)
    /// Read the signature set in Gmail, then call `importedSignature`.
    case importSignature(accountID: String)
    /// Make the labels the rule names, apply it to these threads, then call `applied`.
    case applyRule(Rule, [ThreadKey])
    /// Ask the user for the model provider's key.
    case askKey
    case copyAgentSetup
    /// Have the model read the threads of a company, then call `briefed`.
    case brief(company: String, accountID: String?, language: String)
    /// On the server and here, then call `labelRenamed`. The labels under it are among them.
    case renameLabel([LabelRef], from: String, to: String)
    /// On the server and here, then call `labelDeleted`.
    case deleteLabel([LabelRef], name: String)
    /// Archive these in the background, in parts, then call `tidied`.
    case tidy([ThreadKey])
    /// Put them back, then call `untidied`.
    case untidy([LabelChange])
    case newAgentToken
    case summarize(ThreadKey, language: String)
    case askWorkerSecret
    case checkWorker
    /// Take a message back from the worker; answer with `released`.
    case release(draftID: String, then: AfterRelease)
    /// `rewriting` is the owner's own text, when a skill is to write it again.
    case writeDraft(draftID: String, thread: ThreadKey?, accountID: String, wish: String, rewriting: String?,
                    language: String)
    case tryAI(Rule)
    case answerReview(ReviewItem, String)
    /// Ask Gmail of each account, then call `remoteSearched` with the same number.
    case searchGmail(String, accountIDs: [String], request: Int)
    case cancelGmailSearch
}

public struct OverlayRow: Equatable, Sendable {
    public var title: String
    public var shortcut: String = ""
    public var checked = false
}

/// What of the sidebar is kept between runs.
public struct SidebarState: Equatable, Sendable {
    public var visible: Bool
    /// Closed sections by their kind, closed groups as "kind/name".
    public var closed: Set<String>

    public init(visible: Bool, closed: Set<String>) {
        self.visible = visible
        self.closed = closed
    }
}

public enum ThreadItem: Equatable, Sendable {
    case message(Message, expanded: Bool)
    /// Collapsed middle of a long thread.
    case gap(Int)
}

public struct Toast: Equatable, Sendable {
    public var text: String
    public var canUndo: Bool
    public var seconds: Double = 6
    /// Two archives say the same, and each has its own time on screen.
    private let id = UUID()

    public init(text: String, canUndo: Bool, seconds: Double = 6) {
        (self.text, self.canUndo, self.seconds) = (text, canUndo, seconds)
    }
}

/// All state and keyboard behaviour of the window. No AppKit, so it is tested on Linux.
@MainActor
public final class MailModel {
    public let store: MailStore
    let actions: MailActions
    public var language: Language = .en
    public var text: any Strings { language.strings }
    public var reading: ReadingMode = .auto
    public internal(set) var panes = PaneWidths()
    public internal(set) var menu: ContextMenu?
    var menuActions: [Int: () -> Void] = [:]
    var menuTargets: [ThreadKey] = []
    var menuSerial = 0
    /// Settings cover the list and the thread while this is set.
    public internal(set) var settings: SettingsSection?
    /// The rules or splits editor, in place of the list and the thread.
    public internal(set) var editor: Editor?
    public internal(set) var splits: [Split] = []
    var splitUnread: [String: Int] = [:]
    public internal(set) var rules: [Rule] = []
    /// A rule the last filing suggests. One at a time, and nothing happens without an answer.
    public internal(set) var habit: Habit?
    /// What changed the thread on screen, oldest first.
    public internal(set) var history: [ChangeEntry] = []
    /// Questions a model could not answer, in the accounts on screen.
    public internal(set) var reviews: [ReviewItem] = []
    public internal(set) var aiSettings = AISettings()
    public internal(set) var aiSpent = 0.0
    /// Set by the app: whether a key is in the Keychain.
    public var hasKey = false
    /// Set by the app: whether the server for agents is listening.
    public var agentServer = AgentServer.off
    public internal(set) var agentLog: [AgentEntry] = []
    public internal(set) var summaries: [ThreadKey: Summary] = [:]
    /// The draft the model is writing into.
    public internal(set) var writingDraft: String?
    /// The text given out to be rewritten, and the last rewrite done, so that it can be taken back.
    var rewriting: String?
    var rewritten: (draftID: String, before: String, after: String)?
    /// The skill whose name and text the settings show.
    public internal(set) var editedSkill: String?
    public internal(set) var workerAddress = ""
    public var hasWorkerSecret = false
    public internal(set) var workerStatus = WorkerState.unknown
    /// The waiting message the picker gives another time.
    var rescheduling: String? { didSet { store.held.setTimed(rescheduling) } }
    /// The picker of a time is asking for a typed one.
    public internal(set) var customTime = false
    /// When each snoozed thread returns.
    public internal(set) var snoozes: [ThreadKey: Date] = [:]
    /// What is being waited on, by thread.
    public internal(set) var followUps: [ThreadKey: FollowUp] = [:]
    /// The one address the picker waits for; empty for anyone in To.
    var followUpOnly = ""
    /// Waits the last action ended, so that undo brings them back.
    var lastFollowUps: [FollowUp] = []
    /// Loose ends, by thread, and those the last action closed.
    var ends: [ThreadKey: LooseEnd] = [:]
    var lastClosed: [ClosedEnd] = []
    /// Other addresses the accounts send from.
    var aliases: [String: [String]] = [:]
    public internal(set) var tidyPage = TidyPage()
    public internal(set) var tidyAge = 30
    public internal(set) var tidying: TidyProgress?
    var lastTidy: [LabelChange] = []
    var labelEdited: String?
    var briefs: [String: Brief] = [:]
    /// Answers written ahead, and the one the open reply began with.
    var proposals: [ThreadKey: String] = [:]
    var proposed: (draftID: String, text: String)?
    var companies: [Company] = []
    var companyChoice = CompanyChoice()
    public internal(set) var companyPage: CompanyPage?
    var showsAllCompanies = false
    /// What stands over a thread that begins a group of the list.
    public internal(set) var headings: [ThreadKey: String] = [:]
    /// The rule a dry run is waiting on the model for.
    var asking: Rule?
    /// Runs slow store work. The app moves it off the main thread.
    public var background: (_ work: @escaping @Sendable () throws -> Void,
                            _ done: @escaping @MainActor (Error?) -> Void) -> Void = { work, done in
        do {
            try work()
            done(nil)
        } catch {
            done(error)
        }
    }
    public internal(set) var composer: Composer? { didSet { store.held.setOpen(composer?.draft.id) } }
    public internal(set) var snippets: [Snippet] = []
    /// What `{my_name}` stands for; until one is typed, the Mac's user, set by the app.
    public internal(set) var myName = ""
    public var systemName = ""
    public internal(set) var snippetSelected: String?
    /// Grows when the caret should go to the snippet being edited.
    public internal(set) var snippetEdits = 0
    /// Grows when Esc leaves a field of the snippets page for its list.
    public internal(set) var snippetLeaves = 0
    var deletedSnippet: (Int, Snippet)?
    var insertionSerial = 0
    /// Drafts whose missing attachment was asked about, and which send the question held back.
    /// What was already asked before a send, and the question on screen.
    var sendAsked: Set<String> = []
    var sendQuestion = ""
    /// What the send goes on with once the question is answered.
    var sendOn: (later: Bool, run: () -> Void)?
    var addressBook = AddressBook()
    /// Grows when a signature arrives from outside its box, so the page shows it.
    public internal(set) var signatureImports = 0
    /// How long a sent message can still be taken back.
    public var undoSeconds = 10
    public var notifications = true
    public var dockBadge = true
    public var quoteReplies = true
    public var remoteImages = false
    /// Company icons beside senders. Off until asked for: it tells DuckDuckGo the domains.
    public var senderIcons = false
    /// Colleague photos by account; absent means off.
    public internal(set) var photos: [String: PhotoState] = [:]
    public var afterArchive = AfterArchive.next
    /// What dragging a row with two fingers does, each way.
    public var swipeRight = SwipeAction.archive
    public var swipeLeft = SwipeAction.snooze
    /// The account a new message leaves from, when the window shows all of them.
    public var defaultSender: String?
    /// Which account the settings are showing.
    public internal(set) var settingsAccount: String?
    /// Unread inbox threads across all accounts, for the Dock.
    public private(set) var totalUnread = 0
    /// Set by the app: the size of the database on disk.
    public var databaseSize: Int64 = 0
    public private(set) var login = LoginState.idle
    /// Whose sign-in is waiting or has failed, so that trying again goes to the same one.
    public private(set) var loginKind = ProviderKind.gmail
    /// Stored mail being written, in the accounts on screen.
    private(set) var drafts: [Draft] = []
    var pendingSend: String?
    /// What the last action did to the list, so the window can move what changed place.
    public internal(set) var lastMove = ListMove()
    /// Messages sent off from the composer.
    public internal(set) var sends = 0
    var sendDue = Date.distantPast
    var reportedFailures: Set<String> = []
    public let now: () -> Date
    public var onChange: () -> Void = {}
    public var onEffect: (Effect) -> Void = { _ in }

    public internal(set) var accounts: [Account] = []
    public private(set) var scope: String?
    public internal(set) var mailbox: Mailbox = .inbox
    public internal(set) var threads: [ThreadSummary] = []
    public private(set) var cursor: ThreadKey?
    /// Opened from a notification but not among the listed; it stays while it is being looked at.
    private var revealed: ThreadKey?
    private var overlayTargets: [ThreadKey] = []
    public internal(set) var marked: Set<ThreadKey> = []
    public internal(set) var messages: [Message] = []
    private var expanded: [String: Bool] = [:]
    private var showAll = false
    /// Pictures inside the mails of the thread on screen, by message and part.
    var pictures: [String: [String: Data]] = [:]
    var picturesAsked: [String: Set<String>] = [:]
    /// Calendar parts read so far, by account and message; a nil value could not be read. Kept
    /// across threads: an update is compared with mail that is elsewhere.
    var invitations: [String: CalendarEvent?] = [:]
    var invitationsAsked: Set<String> = []
    var invitationsFailed: Set<String> = []
    var invitationsInFlight: Set<String> = []
    /// Whether a reply is a bare "accepted", once its text has been looked at.
    var quietReplies: [String: Bool] = [:]
    /// Earlier calendar mail that may hold an older version, by account and message.
    var earlierMail: [String: [Message]] = [:]
    var calendarMessages: [String: Message] = [:]
    /// What the list says about threads with calendar mail.
    var calendarRows: [ThreadKey: CalendarRow] = [:]
    var calendarThreads: [ThreadKey: (latest: String, mail: [String])] = [:]
    /// Messages already asked for again because a picture of theirs was not stored.
    var partsAsked: Set<String> = []
    var quoteCache: [String: (html: String, own: String?)] = [:]
    /// The message whose list the reader is being asked about.
    var unsubscribeAsked: String?
    public private(set) var search: String?
    public internal(set) var overlay: Overlay?
    public private(set) var overlayQuery = ""
    public internal(set) var overlayIndex = 0
    public internal(set) var toast: Toast?
    public private(set) var problem: String?
    public private(set) var sidebarVisible = true
    /// Too narrow for a sidebar column: it opens as a drawer over the window instead.
    public private(set) var narrow = false
    public internal(set) var drawerOpen = false
    private var closedSections: Set<LabelKind> = []
    private var closedGroups: Set<String> = []
    private var showAllLabels = false
    private var found: (query: String, threads: [ThreadSummary])?
    public internal(set) var remoteSearch = RemoteSearchState.idle
    /// What Gmail found for the query on screen: message ids by account.
    var remoteHits: [String: [String]] = [:]
    var remoteRequest = 0
    /// Rows of the list that only Gmail found; they do not count towards the limit.
    public internal(set) var remoteAdded = 0
    /// The result the last Enter opened; Enter on it again asks Gmail.
    var enteredResult: ThreadKey?
    /// In a narrow window only one of list and thread is visible.
    public internal(set) var threadInFront = false
    public private(set) var limit = 50
    private var lastChanges: [LabelChange] = []
    /// Snoozes the last action dropped, so that undo brings them back.
    var lastSnoozes: [ThreadKey: Date] = [:]
    /// Marked unread while open: the pending mark as read must not take that back.
    private var keptUnread: Set<ThreadKey> = []
    /// The open thread that is about to be marked as read. For the reader it already is.
    private var pendingRead: ThreadKey?
    /// What is wrong with the rule or split being saved.
    public internal(set) var editorProblem: String?
    var cursorBeforeAction: ThreadKey?
    var bundleSettings = BundleSettings()
    /// The bundles of the list on screen, by the key of their row.
    var bundles: [ThreadKey: MailBundle] = [:]
    var openBundles: Set<ThreadKey> = []
    var bundlesTruncated = false
    public internal(set) var bundleOffer: BundleOffer?
    var bundleLooked: [ThreadKey] = []
    private(set) var labels: [String: [MailLabel]] = [:] { didSet { if labels != oldValue { sortedNames = [:] } } }
    /// By kind and scope: the sidebar asks at every drawing, and many accounts have many labels.
    private var sortedNames: [String: [String]] = [:]
    private(set) var unreadByLabel: [String: Int] = [:]
    private(set) var unreadInbox = 0

    public init(store: MailStore, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.actions = MailActions(store: store)
        self.now = now
        panes = (try? store.paneWidths()) ?? PaneWidths()
    }

    // MARK: Loading

    /// Re-reads the store, keeping the cursor on the same thread or the same position.
    public func reload() {
        attempt {
            let index = threads.firstIndex { $0.key == cursor } ?? 0
            // A reply being written keeps its thread on screen, wherever the mail has moved.
            let pinned = composer?.inline == true ? current : nil
            accounts = try store.accounts()
            if let scope, !accounts.contains(where: { $0.id == scope }) { self.scope = nil }
            labels = [:]
            for account in accounts { labels[account.id] = try store.labels(account.id) }
            unreadByLabel = try store.unreadCountsByLabel(accountID: scope)
            unreadInbox = try store.unreadThreadCount(accountID: scope)
            splits = try store.splits()
            splitUnread = splits.isEmpty ? [:] : try store.unreadCountsBySplit(accountID: scope)
            rules = try store.rules()
            reviews = try store.reviews(accountID: scope)
            aiSettings = try store.aiSettings()
            aiSpent = try store.aiSpent()
            agentLog = try store.agentLog(limit: 8)
            // With splits, the inbox is shown as one of them.
            switch mailbox {
            case .inbox where !splits.isEmpty: mailbox = .split(homeSplit)
            case .split(let id) where splits.isEmpty: mailbox = .inbox
            case .split(let id) where id != Split.rest && !splits.contains { $0.id == id }: mailbox = .split(homeSplit)
            default: break
            }
            totalUnread = scope == nil ? unreadInbox : try store.unreadThreadCount(accountID: nil)
            drafts = try store.drafts(accountID: scope)
            snoozes = try store.snoozes(accountID: scope)
            followUps = Dictionary(try store.followUps(accountID: scope).map { ($0.key, $0) },
                                   uniquingKeysWith: { first, _ in first })
            ends = Dictionary(try store.looseEnds(accountID: scope, now: now()).map { ($0.key, $0) },
                              uniquingKeysWith: { first, _ in first })
            headings = [:]
            proposals = try store.proposals(accountID: scope)
            try loadCompanies()
            aliases = try store.aliases()
            workerAddress = try store.workerAddress()
            let book = try store.snippetBook()
            (snippets, myName) = (book.snippets, book.myName)
            remoteAdded = 0
            bundleSettings = try store.bundleSettings()
            if search != nil { bundles = [:] }
            if let search, !search.trimmingCharacters(in: .whitespaces).isEmpty {
                if let found, found.query == search {
                    threads = found.threads
                } else {
                    threads = try store.search(search, accountID: scope, limit: limit, allowBins: true)
                }
                try addRemoteHits(search)
            } else if let company {
                bundles = [:]
                try listCompany(company)
            } else if mailbox == .looseEnds {
                bundles = [:]
                try listLooseEnds()
            } else if let bundled = try bundledThreads() {
                threads = bundled
            } else {
                threads = try store.threads(mailbox, accountID: scope, limit: limit)
                if mailbox == .drafts {
                    // What waits for its time is listed with the scheduled.
                    let waiting = Set(self.waiting.map { $0.threadID ?? "draft:\($0.id)" })
                    threads.removeAll { waiting.contains($0.threadID) }
                    addLocalDrafts()
                }
                if mailbox == .scheduled { addWaiting() }
                if mailbox == .followUps {
                    for index in threads.indices { threads[index].date = followUps[threads[index].key]?.due ?? threads[index].date }
                }
                if mailbox == .snoozed {
                    for index in threads.indices { threads[index].date = snoozes[threads[index].key] ?? threads[index].date }
                }
            }
            if let pinned { unfold(pinned.key) }
            if let pinned, !threads.contains(where: { $0.key == pinned.key }) {
                threads.insert(pinned, at: min(index, threads.count))
            }
            if cursor == revealed { try keepRevealed() }
            marked.formIntersection(threads.map(\.key))
            if let cursor, !threads.contains(where: { $0.key == cursor }), let header = bundleOf(cursor) {
                // Folded into a bundle since: the cursor stays with it.
                setCursor(header)
            } else if cursor == nil && company != nil {
                // The page of the company, until a thread is chosen.
                try loadMessages()
            } else if !threads.contains(where: { $0.key == cursor }) {
                setCursor(threads.isEmpty ? nil : threads[min(index, threads.count - 1)].key)
            } else {
                try loadMessages()
            }
            let failed = drafts.filter { $0.state == .failed && !reportedFailures.contains($0.id) }
            if let first = failed.first {
                reportedFailures.formUnion(failed.map(\.id))
                toast = Toast(text: text.notSent(first.subject.isEmpty ? text.noSubject : first.subject), canUndo: false)
            }
            if try !store.takePushFailures().isEmpty {
                toast = Toast(text: text.pushRejected, canUndo: false)
            }
            readCalendarThreads()
            lookForBundle()
        }
        onChange()
    }

    /// Whether there is older mail to show.
    public var hasMore: Bool {
        bundles.isEmpty ? threads.count - remoteAdded >= limit : bundlesTruncated
    }

    /// Drafts that Gmail does not know yet have no thread of their own to be listed by.
    private func addLocalDrafts() {
        let listed = Set(threads.map(\.key))
        for draft in drafts where draft.state != .queued {
            let key = ThreadKey(draft.accountID, draft.threadID ?? "draft:\(draft.id)")
            guard !listed.contains(key) else { continue }
            let people = draft.recipients.map { $0.shown }.joined(separator: ", ")
            threads.append(ThreadSummary(accountID: draft.accountID, threadID: key.threadID, subject: draft.subject,
                                         snippet: String(draft.body.prefix(120)), from: people, date: draft.updated,
                                         messageCount: 1, unread: false, participants: people.isEmpty ? [] : [people],
                                         labelIDs: ["DRAFT"]))
        }
        threads.sort { $0.date > $1.date }
    }

    private func addWaiting() {
        for draft in waiting.sorted(by: { ($0.sendAt ?? .distantFuture) < ($1.sendAt ?? .distantFuture) }) {
            let people = draft.recipients.map { $0.shown }.joined(separator: ", ")
            threads.append(ThreadSummary(accountID: draft.accountID, threadID: draft.threadID ?? "draft:\(draft.id)",
                                         subject: draft.subject, snippet: String(draft.body.prefix(120)), from: people,
                                         date: draft.sendAt ?? draft.updated, messageCount: 1, unread: false,
                                         participants: people.isEmpty ? [] : [people], labelIDs: ["DRAFT"]))
        }
    }

    func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = text.databaseError("\(error)") }
    }

    func setCursor(_ key: ThreadKey?) {
        if key != cursor {
            pendingRead = nil
            // A reply belongs to its thread; what was typed is already saved.
            if composer?.inline == true { composer = nil }
            expanded = [:]
            showAll = false
            pictures = [:]
            picturesAsked = [:]
            // What did not come is asked for again.
            invitationsAsked.subtract(invitationsFailed)
            invitationsFailed = []
            quoteCache = [:]
            unsubscribeAsked = nil
        }
        cursor = key
        // A bundle has nothing to show in front of the list.
        if key?.isBundle == true { threadInFront = false }
        if key != revealed { revealed = nil }
        attempt { try loadMessages() }
    }

    private func loadMessages() throws {
        // A draft with a local copy is shown as that, not as a message.
        let own = Set(drafts.compactMap(\.gmailMessageID))
        let shown = bin
        messages = try cursor.map { key in
            try (shown.map { try store.thread(key, in: $0) } ?? store.thread(key)).filter { !own.contains($0.id) }
        } ?? []
        history = try cursor.map { try store.history($0) } ?? []
        // Unread state at the moment of opening decides what starts expanded.
        for (index, message) in messages.enumerated() where expanded[message.id] == nil {
            expanded[message.id] = index == messages.count - 1 || message.labelIDs.contains("UNREAD")
        }
        let missing = messages.filter { $0.bodyText == nil && $0.bodyHTML == nil }.map(\.id)
        if let cursor, !missing.isEmpty { onEffect(.loadBodies(accountID: cursor.accountID, messageIDs: missing)) }
    }

    /// A body did not come. Asked for only because of a missing picture, it is there to read, and the
    /// next look asks again.
    public func bodyFailed(accountID: String, messageID: String) {
        if partsAsked.remove("\(accountID)/\(messageID)") == nil { reportProblem(text.bodyFailed) }
    }

    public func reportProblem(_ text: String?) {
        problem = text
        onChange()
    }

    public func showMore() {
        limit += 50
        reload()
    }

    // MARK: Navigation

    /// The thread under the cursor; the row of a bundle is not one.
    public var current: ThreadSummary? { cursor?.isBundle == true ? nil : threads.first { $0.key == cursor } }

    /// Trash or spam, when that is what the list shows.
    public var bin: Mailbox? {
        guard search != nil else { return mailbox.binLabel != nil ? mailbox : nil }
        return current.flatMap { bin(of: $0) }
    }

    /// The bin of one row. A search can list binned and other threads together.
    public func bin(of thread: ThreadSummary) -> Mailbox? {
        guard search != nil else { return mailbox.binLabel != nil ? mailbox : nil }
        // A search row is of a bin when it was made of its messages.
        return thread.labelIDs.contains("TRASH") ? .trash : thread.labelIDs.contains("SPAM") ? .spam : nil
    }

    /// The bin all the threads an action is for are in; nil when they differ. A key gives back only then.
    public var targetsBin: Mailbox? {
        let bins = Set(targetRows.map { bin(of: $0) })
        return bins.count == 1 ? bins.first! : nil
    }
    var targetsBinned: Bool { !targetRows.isEmpty && targetRows.allSatisfy { bin(of: $0) != nil } }
    /// The actions of a thread are not for a row that stands for something being written.
    public var listsWriting: Bool { search == nil && (mailbox == .drafts || mailbox == .scheduled) }
    /// Mail in spam never calls home.
    public var loadsImages: Bool { remoteImages && bin != .spam }

    public func open(_ key: ThreadKey, byUser: Bool = true) {
        if key.isBundle {
            setCursor(key)
            return byUser ? toggleBundle(key) : onChange()
        }
        setCursor(key)
        threadInFront = true
        if byUser { keptUnread.remove(key) }
        if byUser, current?.unread == true { markReadSoon(key) }
        // Looking at a scheduled message must not take back its sending.
        if byUser, bin == nil, scheduled == nil,
           let draft = localDraft(of: key) ?? drafts.first(where: { "draft:\($0.id)" == key.threadID }) {
            return editDraft(draft.id)
        }
        // A draft written elsewhere is fetched before it can be edited.
        if byUser, mailbox == .drafts || mailbox == .looseEnds && ends[key]?.kind == .draft, let message = messages.last(where: { $0.labelIDs.contains("DRAFT") }) {
            onEffect(.importDraft(accountID: key.accountID, messageID: message.id))
        }
        onChange()
    }

    public func move(_ delta: Int) {
        guard !threads.isEmpty else { return }
        // From the page of a company the first step is onto the first thread.
        let index = threads.firstIndex { $0.key == cursor } ?? (showsCompany ? -1 : 0)
        let next = min(max(index + delta, 0), threads.count - 1)
        setCursor(threads[next].key)
        keptUnread.remove(threads[next].key)
        if current?.unread == true, let cursor { markReadSoon(cursor) }
        onChange()
    }

    private func markReadSoon(_ key: ThreadKey) {
        pendingRead = key
        onEffect(.markReadLater(key))
    }

    /// The one second after opening has passed.
    public func markOpenRead(_ key: ThreadKey) {
        guard key == cursor, marked.isEmpty, !keptUnread.contains(key) else { return }
        pendingRead = nil
        attempt {
            if try !actions.markRead([key]).isEmpty { onEffect(.sync) }
        }
        reload()
    }

    public func go(to box: Mailbox) {
        closeComposer()
        mailbox = box
        show()
    }

    /// nil shows all accounts together. A signed-out account still shows its downloaded mail.
    public func select(account id: String?) {
        closeComposer()
        scope = id
        show()
    }

    /// Without a kind: again with the one in progress, else Google.
    public func signIn(_ kind: ProviderKind? = nil, email: String? = nil) {
        loginKind = kind ?? loginKind
        onEffect(loginKind == .microsoft ? .addMicrosoftAccount(email: email) : .addAccount)
    }

    /// An account that was signed out goes back to its own provider.
    public func signIn(account id: String) {
        let account = accounts.first { $0.id == id }
        signIn(account?.kind ?? .gmail, email: account?.email)
    }

    public func addIMAP(_ accountID: String? = nil) { onEffect(.addIMAP(accountID)) }

    public func setLogin(_ state: LoginState) {
        login = state
        if state == .idle { loginKind = .gmail }
        onChange()
    }

    public func cancelLogin() {
        onEffect(.cancelLogin)
        setLogin(.idle)
    }

    /// The whole window is the way in until there is an account.
    public var firstRun: Bool { accounts.isEmpty && settings == nil && editor == nil }

    private func show() {
        forgetRemoteSearch()
        settings = nil
        editor = nil
        search = nil
        revealed = nil
        marked = []
        limit = 50
        openBundles = []
        bundleLooked = []
        bundleOffer = nil
        cursor = nil
        threadInFront = false
        drawerOpen = false
        reload()
    }

    public func activate(_ row: SidebarRow) {
        switch row.kind {
        case .group: if let target = row.target { go(to: target) } else { toggleGroup(row) }
        case .more: toggleMore()
        case .moreCompanies: toggleMoreCompanies()
        case .rules: showRules()
        case .splits: showSplits()
        case .tidy: showSettings(.tidy)
        case .review: go(to: .review)
        default: if let target = row.target { go(to: target) }
        }
    }

    public func toggleGroup(_ row: SidebarRow) {
        guard let key = row.groupKey else { return }
        if closedGroups.remove(key) == nil { closedGroups.insert(key) }
        onChange()
    }

    public func toggleSection(_ kind: LabelKind) {
        if closedSections.remove(kind) == nil { closedSections.insert(kind) }
        onChange()
    }

    public func toggleMore() {
        showAllLabels.toggle()
        onChange()
    }

    func isClosed(section kind: LabelKind) -> Bool { closedSections.contains(kind) }
    func isClosed(group key: String) -> Bool { closedGroups.contains(key) }
    var showsAllLabels: Bool { showAllLabels }

    /// Messages downloaded so far by running syncs, per account.
    private var syncing: [String: Int] = [:]

    public var syncStatus: String? {
        syncing.isEmpty ? nil : text.syncing(syncing.values.reduce(0, +))
    }

    /// `count` is nil when the account's sync ends.
    public func setSyncProgress(_ accountID: String, _ count: Int?) {
        noteSyncProgress(accountID, count)
        refresh()
    }

    /// Without reading the store again, for the window, which does that once for many accounts.
    public func noteSyncProgress(_ accountID: String, _ count: Int?) { syncing[accountID] = count }

    public var sidebarState: SidebarState {
        get { SidebarState(visible: sidebarVisible, closed: closedGroups.union(closedSections.map(\.rawValue))) }
        set {
            sidebarVisible = newValue.visible
            closedSections = Set(newValue.closed.compactMap(LabelKind.init(rawValue:)))
            closedGroups = newValue.closed.filter { $0.contains("/") }
            onChange()
        }
    }

    public var sidebarShown: Bool { narrow ? drawerOpen : sidebarVisible }

    public func toggleSidebar() {
        if narrow { drawerOpen.toggle() } else { sidebarVisible.toggle() }
        onChange()
    }

    /// Set by the view while it lays out, so it does not ask for another layout.
    public func setNarrow(_ value: Bool) {
        guard value != narrow else { return }
        narrow = value
        drawerOpen = false
    }

    public func back() {
        if composer?.inline == true { closeComposer() }
        if company != nil { setCursor(nil) }
        threadInFront = false
        onChange()
    }

    public func toggleMark(_ key: ThreadKey? = nil) {
        guard let key = key ?? cursor else { return }
        if marked.remove(key) == nil { marked.insert(key) }
        onChange()
    }

    public func clearMarks() {
        marked = []
        onChange()
    }

    public func toggleMessage(_ id: String) {
        expanded[id] = !(expanded[id] ?? false)
        onChange()
    }

    public func expandAll() {
        showAll.toggle()
        for message in messages { expanded[message.id] = showAll }
        if !showAll, let last = messages.last { expanded[last.id] = true }
        onChange()
    }

    public func revealGap() {
        showAll = true
        onChange()
    }

    public var threadItems: [ThreadItem] {
        let all = messages.map { ThreadItem.message($0, expanded: expanded[$0.id] ?? false) }
        // Long threads show the first and the last two; unread ones are never hidden.
        guard !showAll, messages.count > 4 else { return all }
        let middle = messages[1..<(messages.count - 2)]
        if middle.contains(where: { expanded[$0.id] == true }) { return all }
        return [all[0], .gap(middle.count)] + all.suffix(2)
    }

    // MARK: Settings

    public func showSettings(_ section: SettingsSection = .general) {
        if section == .tidy { loadTidy() }
        closeComposer()
        editor = nil
        settings = section
        overlay = nil
        onChange()
    }

    public func closeSettings() {
        settings = nil
        onChange()
    }

    public func setLanguage(_ value: Language) {
        language = value
        toast = nil
        onEffect(.saveLanguage(value))
        reload()
    }

    public func setNotifications(_ value: Bool) {
        notifications = value
        onEffect(.saveNotifications(value))
        onChange()
    }

    /// A click on a notification.
    public func reveal(_ key: ThreadKey?) {
        overlay = nil
        closeComposer()
        select(account: nil)
        // The inbox is shown split, so go to the split that holds the thread.
        let split = splits.isEmpty ? nil : key.flatMap { try? store.split(of: $0) }
        go(to: split.map(Mailbox.split) ?? .inbox)
        guard let key else { return }
        if let header = bundleOf(key) {
            openBundles.insert(header)
            reload()
        }
        // A rule may have moved it out of the inbox before the click.
        if !threads.contains(where: { $0.key == key }), let box = home(of: key) { go(to: box) }
        // Archived without a label, or older than the rows loaded.
        revealed = key
        attempt { try keepRevealed() }
        if threads.contains(where: { $0.key == key }) { open(key) }
    }

    /// Re-reads the store for news from outside. The thread being read stays on screen and under the keys,
    /// also when it was moved elsewhere or pushed out of the rows loaded.
    public func refresh() {
        if let cursor, !cursor.isBundle, search == nil, !listsWriting { revealed = cursor }
        reload()
    }

    /// Puts the cursor on a thread, listed here or not.
    func bringUp(_ key: ThreadKey) {
        guard key != cursor else { return }
        revealed = key
        attempt { try keepRevealed() }
        if threads.contains(where: { $0.key == key }) { setCursor(key) }
    }

    private func keepRevealed() throws {
        guard let key = revealed, search == nil, bundleOf(key) == nil, !threads.contains(where: { $0.key == key }),
              let thread = try store.summary(key) else { return }
        threads.insert(thread, at: threads.firstIndex { $0.date < thread.date } ?? threads.count)
    }

    /// Where a thread that left the inbox is listed: its folder, else one of its labels.
    private func home(of key: ThreadKey) -> Mailbox? {
        let ids = Set(((try? store.thread(key)) ?? []).flatMap(\.labelIDs))
        let own = (labels[key.accountID] ?? []).filter { !ids.contains("INBOX") && !$0.isSystem && ids.contains($0.id) }
        return (own.first { $0.kind == .folder } ?? own.first).map { .named($0.name) }
    }

    public func openAttachment(_ attachment: Attachment, of messageID: String, save: Bool = false) {
        guard let cursor else { return }
        onEffect(.openAttachment(accountID: cursor.accountID, messageID: messageID, attachment, save: save))
    }

    public func setReading(_ value: ReadingMode) {
        reading = value
        onEffect(.saveReading(value))
        onChange()
    }

    // MARK: Search

    public func startSearch(_ text: String = "") {
        closeComposer()
        forgetRemoteSearch()
        search = text
        overlay = nil
        threadInFront = false
        reload()
    }

    public func setSearch(_ text: String) {
        guard search != nil else { return }
        if search != text { forgetRemoteSearch() }
        search = text
        cursor = nil
        reload()
    }

    /// Like `setSearch`, with results already fetched in the background.
    public func setSearch(_ text: String, found threads: [ThreadSummary]) {
        found = (text, threads)
        setSearch(text)
        found = nil
    }

    public func closeSearch() {
        forgetRemoteSearch()
        search = nil
        cursor = nil
        reload()
    }

    // MARK: Actions

    /// Marked threads, or the one under the cursor.
    public var targets: [ThreadKey] {
        unfolded(marked.isEmpty ? [cursor].compactMap { $0 } : threads.map(\.key).filter(marked.contains))
    }

    @discardableResult
    func perform(_ text: (Int) -> String, way: ListMove.Way = .none, on keys: [ThreadKey]? = nil,
                 _ work: ([ThreadKey]) throws -> [LabelChange]) -> Bool {
        let targets = keys ?? targets
        guard !targets.isEmpty else { return false }
        var done = false
        let bundled = onBundle
        attempt {
            let changes = try work(targets)
            guard !changes.isEmpty else { return }
            done = true
            lastMove.note(way)
            lastChanges = changes
            lastSnoozes = [:]
            lastFollowUps = []
            lastClosed = []
            lastTidy = []
            revealed = nil
            pendingSend = nil
            cursorBeforeAction = cursor
            toast = Toast(text: text(targets.count), canUndo: true)
            marked = []
            onEffect(.sync)
        }
        reload()
        // Clearing a bundle says nothing about where its sender belongs.
        if done && !bundled { lookForHabit(targets) }
        return done
    }

    /// After an action that takes the thread out of the list, go where the setting says.
    func leaving(_ action: () -> Bool) {
        let index = threads.firstIndex { $0.key == cursor } ?? 0
        let single = marked.isEmpty
        // The next thread is already under the cursor; the other choices move from there.
        guard action(), single else { return }
        switch afterArchive {
        case .next: break
        case .previous: if index > 0, !threads.isEmpty { open(threads[min(index, threads.count) - 1].key, byUser: false) }
        case .list: back()
        }
    }

    public func archive() {
        // Out of the trash or spam is what "done with it" means there.
        if targetsBinned { return restore() }
        if mailbox == .snoozed {
            // Done with it: it is not to return. It is already out of the inbox.
            let keys = targets
            attempt {
                try store.unsnooze(keys)
                remember(try actions.archive(keys))
                lastMove.note(.right)
                toast = Toast(text: text.archived(keys.count), canUndo: false)
                marked = []
            }
            return reload()
        }
        if mailbox == .looseEnds && search == nil { return finish(archiving: true) }
        // A binned row among others is left alone, with whatever else its thread holds.
        guard targetsCan(.archive) else { return }
        let live = targets { $0 == nil }
        // Archived by hand, a mail is answered enough. A day to keep is not: it stays.
        let open = live.filter { ends[$0] != nil }
        let kept = open.compactMap { ends[$0]?.due }.min { $0.day < $1.day }
        var closed: [ClosedEnd] = []
        leaving {
            let done = puttingAway(live, saying: { self.text.archived($0) }) {
                perform({ self.text.archived($0) }, way: .right, on: live) {
                    let changes = try actions.archive($0)
                    if !changes.isEmpty { closed = try store.closeLooseEnds(open, keepingDays: true) }
                    return changes
                }
            }
            guard done else { return false }
            lastClosed = closed
            if let kept, let shown = toast?.text {
                toast?.text = "\(shown). \(text.staysOpen(dueText(kept)))"
                onChange()
            }
            return true
        }
    }

    /// In the trash the same key takes the thread back out.
    public func trash() {
        if targetsBin == .trash { return restore() }
        guard !listsWriting else { return }
        let rest = targets { $0 != .trash }
        leaving {
            puttingAway(rest, firedOnly: false, saying: { self.text.trashed($0) }) {
                thrownAway({ self.text.trashed($0) }, on: rest) { try actions.trash($0) }
            }
        }
    }

    /// Thrown away is not put away: the time of a snooze goes with the thread.
    private func thrownAway(_ text: (Int) -> String, on keys: [ThreadKey],
                            _ work: ([ThreadKey]) throws -> [LabelChange]) -> Bool {
        let due = snoozes.filter { keys.contains($0.key) }
        guard perform(text, way: .left, on: keys, work) else { return false }
        if !due.isEmpty {
            attempt { try store.unsnooze(Array(due.keys)) }
            lastSnoozes = due
            reload()
        }
        return true
    }

    /// In spam the same key says it is not.
    public func reportSpam() {
        if targetsBin == .spam { return restore() }
        guard !listsWriting, !onBundle, targetsCan(.spam) else { return }
        let live = targets { $0 == nil }
        leaving {
            puttingAway(live, firedOnly: false, saying: { self.text.reportedSpam($0) }) {
                thrownAway({ self.text.reportedSpam($0) }, on: live) { try actions.markSpam($0) }
            }
        }
    }

    public func restore() {
        let bins = Dictionary(targetRows.compactMap { row in bin(of: row).map { (row.key, $0) } },
                              uniquingKeysWith: { first, _ in first })
        guard !bins.isEmpty else { return }
        leaving {
            perform({ self.text.restored($0) }, way: .right, on: targets.filter { bins[$0] != nil }) { keys in
                try keys.flatMap { try actions.restore([$0], from: bins[$0]!) }
            }
        }
    }

    /// The targets whose row is in a wanted bin, or in none. A target without a row counts as in none.
    private func targets(where wanted: (Mailbox?) -> Bool) -> [ThreadKey] {
        let bins = Dictionary(targetRows.map { ($0.key, bin(of: $0)) }, uniquingKeysWith: { first, _ in first })
        return targets.filter { wanted(bins[$0] ?? nil) }
    }

    private var targetRows: [ThreadSummary] {
        var keys = Set(targets)
        // Rows of closed bundles are not in the list; open ones are in both places.
        return (threads + bundles.values.flatMap(\.threads)).filter { keys.remove($0.key) != nil }
    }

    /// Whether the account can do this. The window hides what it cannot.
    public func can(_ accountID: String?, _ capability: ProviderCapabilities) -> Bool {
        accounts.first { $0.id == accountID }?.capabilities.contains(capability) ?? false
    }

    /// True when every account the action is for can do it.
    public func targetsCan(_ capability: ProviderCapabilities) -> Bool {
        targets.allSatisfy { can($0.accountID, capability) }
    }

    public var canOpenOnWeb: Bool { cursor.map { !$0.isBundle && can($0.accountID, .webLink) } ?? false }

    public var targetsStarred: Bool {
        let rows = targetRows
        return !rows.isEmpty && rows.allSatisfy { $0.labelIDs.contains("STARRED") }
    }

    public var targetsUnread: Bool {
        if marked.isEmpty && pendingRead != nil && pendingRead == cursor { return false }
        return targetRows.contains { $0.unread }
    }

    public func toggleStar() {
        guard bin == nil, !listsWriting, !onBundle, targetsCan(.star) else { return }
        let on = !targetsStarred
        perform({ on ? self.text.starred($0) : self.text.unstarred($0) }) { try actions.star($0, on: on) }
    }

    public func toggleRead() {
        guard !listsWriting else { return }
        setRead(targetsUnread)
    }

    /// Every thread the list has loaded.
    public func selectAll() {
        marked = Set(threads.map(\.key).filter { !$0.threadID.hasPrefix("draft:") })
        onChange()
    }

    public func undo() {
        if undoSend() { return }
        if !lastTidy.isEmpty {
            let changes = lastTidy
            lastTidy = []
            toast = nil
            tidying = TidyProgress(done: 0, total: 0)
            onChange()
            return onEffect(.untidy(changes))
        }
        guard !lastChanges.isEmpty || !lastFollowUps.isEmpty || !lastClosed.isEmpty else { return }
        // A reply belongs to the thread it was begun in, and the cursor goes elsewhere. It is saved.
        if composer?.inline == true { closeComposer() }
        attempt {
            try store.revert(lastChanges)
            try store.restoreFollowUps(lastFollowUps)
            try store.reopenLooseEnds(lastClosed)
            for (key, date) in lastSnoozes { _ = try store.snooze([key], until: date) }
        }
        lastMove.noteReturn()
        withdrawHabit()
        lastChanges = []
        lastSnoozes = [:]
        lastFollowUps = []
        lastClosed = []
        toast = nil
        cursor = cursorBeforeAction
        onEffect(.sync)
        reload()
    }

    /// Makes a change made elsewhere the one that undo takes back.
    func remember(_ changes: [LabelChange]) {
        lastChanges = changes
        lastSnoozes = [:]
        lastFollowUps = []
        lastClosed = []
        lastTidy = []
        revealed = nil
        pendingSend = nil
        cursorBeforeAction = cursor
    }

    /// A row swiped. It acts on that row, or on all marked when the row is one of them, and leaves
    /// the reading position and the marks elsewhere alone.
    public func swipe(_ key: ThreadKey, _ action: SwipeAction) {
        guard action != .none, !key.threadID.hasPrefix("draft:"),
              let thread = threads.first(where: { $0.key == key }) else { return }
        // A picker asks more first, so the row becomes the one it asks about.
        if action == .snooze || action == .folder || action == .label {
            if !marked.contains(key) {
                marked = []
                setCursor(key)
            }
            switch action {
            case .snooze: showSnooze()
            case .folder: show(.folders)
            default: show(.labels)
            }
            return
        }
        let kept = marked
        if !marked.contains(key) && (key != cursor || !marked.isEmpty) { marked = [key] }
        switch action {
        case .archive: archive()
        case .toggleRead: setRead(thread.unread)
        case .trash: trash()
        default: break
        }
        if !kept.contains(key) {
            marked = kept
            onChange()
        }
    }

    private func setRead(_ read: Bool) {
        let count = targets.count, stillUnread = !read && targetRows.contains { $0.unread }
        if !read {
            keptUnread.formUnion(targets)
            pendingRead = nil
        }
        let binned = Set(targetRows.filter { bin(of: $0) != nil }.map(\.key))
        let changed = perform({ read ? self.text.markedRead($0) : self.text.markedUnread($0) }) { keys in
            if read { return try actions.markRead(keys) }
            return try keys.flatMap { try actions.markUnread([$0], binned: binned.contains($0)) }
        }
        // Nothing to change when it was not read yet; the key still did something.
        if !changed && stillUnread {
            toast = Toast(text: text.markedUnread(count), canUndo: false)
            onChange()
        }
    }

    public func dismissToast() {
        toast = nil
        pendingSend = nil
        onChange()
    }

    /// Folder or label names across the accounts in scope, one per name whatever the case.
    /// A name that is a folder in any account is a folder.
    public func names(_ kind: LabelKind) -> [String] {
        let shown = scope.map { [$0] } ?? accounts.map(\.id), key = "\(kind)/" + shown.joined(separator: "/")
        if let known = sortedNames[key] { return known }
        let folders = folderNames
        var seen: Set<String> = []
        var found: [(folded: String, name: String)] = []
        for label in shown.flatMap({ labels[$0] ?? [] }) where !label.isSystem && folders.contains(label.name.lowercased()) == (kind == .folder) {
            found.append((Folding.fold(label.name), label.name))
        }
        found.sort { $0.folded == $1.folded ? $0.name < $1.name : $0.folded < $1.folded }
        let names = found.map(\.name).filter { seen.insert($0.lowercased()).inserted }
        sortedNames[key] = names
        return names
    }

    private var folderNames: Set<String> {
        Set(labels.values.joined().filter { $0.kind == .folder && !$0.isSystem }.map { $0.name.lowercased() })
    }

    public func labelNames(of thread: ThreadSummary) -> [String] {
        (labels[thread.accountID] ?? []).filter { !$0.isSystem && thread.labelIDs.contains($0.id) }.map(\.name)
    }

    public func folders(of thread: ThreadSummary) -> [String] {
        let folderNames = folderNames
        return (labels[thread.accountID] ?? []).filter {
            folderNames.contains($0.name.lowercased()) && thread.labelIDs.contains($0.id)
        }.map(\.name)
    }

    /// Turns a label into a folder or back, in every account that has it.
    public func setKind(_ name: String, _ kind: LabelKind) {
        attempt {
            for (account, list) in labels {
                for label in list where MailLabel.sameName(label.name, name) && !label.isSystem {
                    try store.setLabelKind(account, label.id, kind)
                }
            }
        }
        reload()
    }

    private func targetAccounts(missing name: String, among keys: [ThreadKey]) -> [String] {
        Set(keys.map(\.accountID)).filter { id in !(labels[id] ?? []).contains { MailLabel.sameName($0.name, name) } }.sorted()
    }

    private func isOnAllTargets(_ name: String) -> Bool {
        let rows = targetRows
        return !rows.isEmpty && rows.allSatisfy { labelNames(of: $0).contains { MailLabel.sameName($0, name) } }
    }

    /// Moves to the folder, or toggles the label, chosen in the picker. Creates it first where missing.
    public func apply(name: String, as kind: LabelKind, on chosen: [ThreadKey]? = nil) {
        labelsChanged() // the label may have just been created
        let keys = chosen ?? targets
        let missing = targetAccounts(missing: name, among: keys)
        if !missing.isEmpty {
            onEffect(.createLabel(name: name, kind: kind, accountIDs: missing, keys: keys))
            return
        }
        if kind == .folder {
            puttingAway(keys, saying: { self.text.moved(to: name, $0) }) {
                perform({ self.text.moved(to: name, $0) }, way: .left, on: keys) { try actions.move($0, toFolder: name) }
            }
        } else {
            // One made for these threads goes on them; it cannot be on all of them already.
            let on = chosen != nil || !isOnAllTargets(name)
            perform({ on ? self.text.added(name, $0) : self.text.removed(name, $0) }, on: keys) {
                try actions.setLabel($0, name: name, on: on)
            }
        }
    }

    private func labelsChanged() {
        attempt { for account in accounts { labels[account.id] = try store.labels(account.id) } }
    }

    // MARK: Overlay

    /// `query` is there from the first drawing: the field is filled once, as it opens.
    public func show(_ kind: Overlay, query: String = "") {
        if ![.commands, .sendLater, .followUp, .aiDraft, .shortcuts, .snippetName, .sendCheck, .renameLabel, .deleteLabel, .sender, .account].contains(kind) && targets.isEmpty { return }
        // Trash and spam only give back or keep.
        if bin != nil && [.folders, .labels, .snooze].contains(kind) || kind == .snooze && !targetsCan(.archive) { return }
        overlay = kind
        overlayTargets = targets
        overlayQuery = query
        overlayIndex = 0
        onChange()
    }

    public func closeOverlay() {
        overlay = nil
        rescheduling = nil
        onChange()
    }

    public func setOverlayQuery(_ text: String) {
        overlayQuery = text
        overlayIndex = 0
        onChange()
    }

    public var overlayTitle: String {
        switch overlay {
        case .folders: text.moveToFolder
        case .labels: text.labels
        case .snooze: customTime ? text.typeTime : text.snoozeUntil
        case .sendLater: customTime ? text.typeTime : text.sendLater
        case .followUp: customTime ? text.typeDays : text.remindMe
        case .aiDraft: text.wishHint
        case .snippetName: text.snippetName
        case .sendCheck: sendQuestion
        case .renameLabel: text.renameLabel
        case .deleteLabel: deleteLabelTitle
        case .sender: text.pickSender
        case .account: text.pickAccount
        case .shortcuts: text.keyboardShortcuts
        default: text.commands
        }
    }

    private var commandList: [(OverlayRow, () -> Void)] {
        let text = text
        // Over a message being written only what concerns it.
        if composer != nil {
            var list: [(OverlayRow, () -> Void)] = [
                (OverlayRow(title: text.send, shortcut: "⌘↩"), { self.send() }),
                (OverlayRow(title: text.sendLater, shortcut: "⌘⇧↩"), { self.showSendLater() }),
                (OverlayRow(title: text.remindMe), { self.showFollowUp() }),
            ]
            if canDraft { list.append((OverlayRow(title: text.writeWithAI, shortcut: "⌘J"), { self.showDraftWish() })) }
            if senderChoices.count > 1 { list.append((OverlayRow(title: text.pickSender + "…"), { self.pickSender() })) }
            if opensWithProposal { list.append((OverlayRow(title: text.startEmpty), { self.startEmpty() })) }
            if canUndoRewrite { list.append((OverlayRow(title: text.undoRewrite), { self.undoRewrite() })) }
            return list + snippetEntries
        }
        var list: [(OverlayRow, () -> Void)] = [
            (OverlayRow(title: text.newMessage, shortcut: "C"), { self.compose() }),
            (OverlayRow(title: text.reply, shortcut: "R"), { self.reply() }),
            (OverlayRow(title: text.replyAll, shortcut: "A"), { self.replyAll() }),
            (OverlayRow(title: text.forward, shortcut: "F"), { self.forward() }),
            (OverlayRow(title: text.mark, shortcut: "X"), { self.toggleMark() }),
            (OverlayRow(title: text.menuSelectAll, shortcut: "⌘A"), { self.selectAll() }),
            (OverlayRow(title: text.expandThread, shortcut: "O"), { self.expandAll() }),
            (OverlayRow(title: text.undo, shortcut: "Z"), { self.undo() }),
            (OverlayRow(title: text.searchMail, shortcut: "/"), { self.startSearch() }),
            (OverlayRow(title: text.toggleSidebar, shortcut: "["), { self.toggleSidebar() }),
            (OverlayRow(title: text.refresh, shortcut: "⌘R"), { self.onEffect(.sync) }),
            (OverlayRow(title: text.addAccount), { self.signIn(.gmail) }),
            (OverlayRow(title: text.addMicrosoftAccount), { self.signIn(.microsoft) }),
            (OverlayRow(title: text.settings, shortcut: "⌘,"), { self.showSettings() }),
            (OverlayRow(title: text.rulesTitle), { self.showRules() }),
            (OverlayRow(title: text.splitsTitle), { self.showSplits() }),
            (OverlayRow(title: text.tidyTitle), { self.showSettings(.tidy) }),
            (OverlayRow(title: text.snippetsTitle), { self.showSettings(.snippets) }),
            (OverlayRow(title: text.keyboardShortcuts, shortcut: "?"), { self.show(.shortcuts) }),
        ]
        if canBundleSender {
            list.append((OverlayRow(title: senderIsBundled ? text.unbundleSender : text.bundleSender, shortcut: "B"),
                         { self.bundleSender() }))
        }
        if canOpenOnWeb, let at = list.firstIndex(where: { $0.0.title == text.refresh }) {
            list.insert((OverlayRow(title: text.openInGmail), { self.openInGmail() }), at: at)
        }
        list.insert(contentsOf: threadCommands, at: 4)
        if canMakeRule {
            list.append((OverlayRow(title: text.ruleFromThread), { self.ruleFromThread() }))
        }
        let inboxes: [(String, Mailbox)] = splits.isEmpty ? [(text.inbox, .inbox)]
            : (splits.map(\.id) + [Split.rest]).map { (splitName($0), .split($0)) }
        let boxes: [(String, Mailbox)] = inboxes + [(text.looseEndsTitle, .looseEnds), (text.starredTitle, .starred), (text.drafts, .drafts),
                                                    (text.sent, .sent), (text.allMail, .allMail),
                                                    (text.spamTitle, .spam), (text.trashTitle, .trash),
                                                    (text.snoozedTitle, .snoozed), (text.scheduledTitle, .scheduled),
                                                    (text.followUpsTitle, .followUps)]
            + (names(.folder) + names(.label)).map { ($0, .named($0)) }
        if let domain = targetCompany {
            list.insert((OverlayRow(title: text.allFrom(Company.name(domain)), shortcut: "G"), { self.openCompany() }), at: 4)
        }
        if case .named(let name) = mailbox, canEditLabel(name) {
            list.append((OverlayRow(title: "\(text.renameLabel): \(name)"), { self.askRename(name) }))
            list.append((OverlayRow(title: "\(text.deleteLabel): \(name)"), { self.askDelete(name) }))
        }
        for company in companies.prefix(30) {
            list.append((OverlayRow(title: text.goTo(Company.name(company.domain))), { self.go(to: .company(company.domain)) }))
        }
        for (title, box) in boxes {
            list.append((OverlayRow(title: text.goTo(title)), { self.go(to: box) }))
        }
        list.append((OverlayRow(title: text.allAccountsCommand), { self.select(account: nil) }))
        for account in accounts {
            list.append((OverlayRow(title: text.accountCommand(displayName(account))), { self.select(account: account.id) }))
        }
        for mode in ReadingMode.allCases where mode != reading {
            list.append((OverlayRow(title: text.openMailAs(mode)), { self.setReading(mode) }))
        }
        // Each in its own words, so the way back is readable.
        for other in Language.allCases where other != language {
            list.append((OverlayRow(title: "Language / Język: \(other.name)"), { self.setLanguage(other) }))
        }
        if canSummarize {
            list.append((OverlayRow(title: text.summarize, shortcut: "S"), { self.summarize() }))
        }
        return list
    }

    private var threadCommands: [(OverlayRow, () -> Void)] {
        let text = text
        let read = (OverlayRow(title: targetsUnread ? text.markRead : text.markUnread, shortcut: "U"),
                    { self.toggleRead() })
        if let bin = targetsBin {
            let back = (OverlayRow(title: bin == .spam ? text.notSpam : text.restore, shortcut: "E"),
                        { self.restore() })
            return bin == .spam ? [back, (OverlayRow(title: text.trashAction, shortcut: "#"), { self.trash() }), read]
                : [back, read]
        }
        var list: [(OverlayRow, () -> Void)] = [
            (OverlayRow(title: text.archive, shortcut: "E"), { self.archive() }),
            (OverlayRow(title: text.snooze + "…", shortcut: "H"), { self.showSnooze() }),
            (OverlayRow(title: text.moveToFolder + "…", shortcut: "V"), { self.show(.folders) }),
            (OverlayRow(title: text.labels + "…", shortcut: "L"), { self.show(.labels) }),
        ]
        if canFinish { list.insert((OverlayRow(title: text.finish, shortcut: "D"), { self.finish() }), at: 1) }
        if !listsWriting { list.append((OverlayRow(title: text.remindMe, shortcut: "W"), { self.showFollowUp() })) }
        if !listsWriting {
            list += [
                (OverlayRow(title: text.trashAction, shortcut: "#"), { self.trash() }),
                (OverlayRow(title: text.reportSpam, shortcut: "!"), { self.reportSpam() }),
                (OverlayRow(title: targetsStarred ? text.unstar : text.star, shortcut: "*"), { self.toggleStar() }),
                read,
            ]
        }
        // What the account cannot do is not offered.
        var hidden: Set<String> = []
        if !targetsCan(.archive) { hidden.formUnion([text.archive, text.snooze + "…"]) }
        if !targetsCan(.spam) { hidden.insert(text.reportSpam) }
        if !targetsCan(.star) { hidden.formUnion([text.star, text.unstar]) }
        if onBundle { hidden.formUnion([text.reportSpam, text.star, text.unstar]) }
        return list.filter { !hidden.contains($0.0.title) }
    }

    private var overlayEntries: [(OverlayRow, () -> Void)] {
        let raw = overlayQuery.trimmingCharacters(in: .whitespaces)
        let query = Folding.fold(raw)
        func matches(_ title: String) -> Bool { query.isEmpty || Folding.fold(title).contains(query) }
        switch overlay {
        case nil:
            return []
        case .snooze, .sendLater:
            return laterEntries
        case .snippetName:
            return snippetNameEntries
        case .sendCheck:
            return sendCheckEntries
        case .renameLabel:
            return renameLabelEntries
        case .deleteLabel:
            return deleteLabelEntries
        case .sender:
            return senderEntries(matches)
        case .account:
            return accountEntries(matches)
        case .followUp:
            return followUpEntries
        case .shortcuts:
            return shortcutRows.filter { matches($0.title) || matches($0.shortcut) }.map { ($0, {}) }
        case .aiDraft:
            return wishRows(raw)
        case .commands:
            var list = commandList.filter { matches($0.0.title) }
            if !raw.isEmpty && composer == nil {
                list.append((OverlayRow(title: text.searchFor(raw)), { self.startSearch(raw) }))
            }
            return list
        case .folders, .labels:
            let kind: LabelKind = overlay == .folders ? .folder : .label
            let names = names(kind)
            var list: [(OverlayRow, () -> Void)] = names.filter(matches).map { name in
                (OverlayRow(title: name, checked: isOnAllTargets(name)), { self.apply(name: name, as: kind) })
            }
            let taken = (names + self.names(kind == .folder ? .label : .folder)).map(Folding.fold)
            if !raw.isEmpty && !taken.contains(query) {
                list.append((OverlayRow(title: text.create(raw)), { self.apply(name: raw, as: kind) }))
            }
            return list
        }
    }

    public var overlayRows: [OverlayRow] { overlayEntries.map(\.0) }

    public func choose(_ index: Int) {
        let entries = overlayEntries
        guard entries.indices.contains(index) else { return }
        // The sheet only informs: whatever is under it stays.
        if overlay == .shortcuts { return closeOverlay() }
        // A sync may have taken the thread away under the list: then nothing is done to its neighbour.
        if composer == nil, [.folders, .labels, .snooze, .followUp, .commands].contains(overlay), targets != overlayTargets {
            return closeOverlay()
        }
        overlay = nil
        // A command acts on the mail, so the mail comes back into view.
        settings = nil
        editor = nil
        entries[index].1()
        onChange()
    }

    // MARK: Keyboard

    /// Returns false when the key is not ours. While a text field is edited pass `typing`.
    @discardableResult
    public func handle(_ key: Key, command: Bool = false, shift: Bool = false, typing: Bool = false) -> Bool {
        if menu != nil {
            // A shortcut with ⌘ closes the menu and does its own work.
            if !command { return menuKey(key) }
            closeMenu()
        }
        // While something is being written, mail keys do nothing.
        if composer != nil && overlay == nil {
            if command {
                if key == .character("j") {
                    showDraftWish()
                    return true
                }
                if key == .character("k") {
                    closeSnippetList()
                    show(.commands)
                    return true
                }
                guard key == .enter else { return false }
                if shift { showSendLater() } else { send() }
                return true
            }
            if key == .escape {
                // A list of addresses or snippets closes first, and only it.
                if closeSnippetList() || closeCompletion() {
                    onChange()
                    return true
                }
                closeComposer()
                return true
            }
            return !typing
        }
        if firstRun && overlay == nil && !command {
            if key == .enter && login != .waiting { signIn() }
            else if key == .escape && login != .idle { cancelLogin() }
            else { return false }
            return true
        }
        if editor != nil && overlay == nil {
            if command && key == .enter {
                saveEditor()
                return true
            }
            if !command && key == .escape {
                closeEditor()
                return true
            }
        }
        if command {
            switch key {
            case .character("k"):
                if overlay == .commands { closeOverlay() } else { show(.commands) }
            case .character("r"): onEffect(.sync)
            case .character(","): showSettings()
            case .character("z") where !typing && settings == nil: undo()
            case .character("a") where !typing && settings == nil && editor == nil && overlay == nil: selectAll()
            default: return false
            }
            return true
        }
        if key == .escape {
            if typing && settings == .snippets && overlay == nil {
                snippetLeaves += 1
                onChange()
                return true
            }
            escape()
            return true
        }
        if overlay != nil {
            let count = overlayRows.count
            switch key {
            case .down where count > 0: overlayIndex = (overlayIndex + 1) % count
            case .up where count > 0: overlayIndex = (overlayIndex + count - 1) % count
            case .enter: choose(overlayIndex)
            // A digit picks a time at once.
            case .character(let c) where [.sendCheck, .deleteLabel].contains(overlay)
                || (overlay == .snooze || overlay == .sendLater || overlay == .followUp) && !customTime:
                guard let digit = c.wholeNumberValue, (1...count).contains(digit) else { return true }
                choose(digit - 1)
            default: return false
            }
            onChange()
            return true
        }
        if !typing && key == .character("?") {
            show(.shortcuts)
            return true
        }
        // Mail keys must not act on a list that is not on screen.
        if settings != nil || editor != nil {
            if settings == .snippets && !typing && snippetKey(key) { return true }
            guard !typing, key == .character("[") else { return false }
            toggleSidebar()
            return true
        }
        if !typing, answerKey(key) { return true }
        if !typing, bundleKey(key) { return true }
        if typing {
            // Only the search field: Enter and arrows leave it for the results.
            guard search != nil, key == .enter || key == .down else { return false }
            if key == .enter { enterSearch() } else if let cursor { open(cursor) }
            return true
        }
        switch key {
        case .character("j"), .down: move(1)
        case .character("k"), .up: move(-1)
        case .enter: if search != nil { enterSearch() } else if let cursor { open(cursor) }
        case .character("c"): compose()
        case .character("r"): reply()
        case .character("a"): replyAll()
        case .character("f"): forward()
        case .character("e"): archive()
        case .character("d"): finish()
        case .character("#"), .character("\u{7F}"): trash()
        case .character("!"): reportSpam()
        case .character("*"): toggleStar()
        case .character("u"): toggleRead()
        case .character("h"): showSnooze()
        case .character("w"): showFollowUp()
        case .character("s"): summarize()
        case .character("v"): show(.folders)
        case .character("l"): show(.labels)
        case .character("x"): toggleMark()
        case .character("b"): bundleSender()
        case .character("g"): openCompany()
        case .character("o"): expandAll()
        case .character("z"): undo()
        case .character("/"): startSearch()
        case .character("["): toggleSidebar()
        default: return false
        }
        return true
    }

    /// The first Enter opens the result; with nothing to open, or on the same result again,
    /// it asks Gmail.
    private func enterSearch() {
        guard let cursor, !(threadInFront && enteredResult == cursor) else { return searchGmail() }
        enteredResult = cursor
        open(cursor)
    }

    private func escape() {
        if overlay != nil { closeOverlay() }
        else if drawerOpen { toggleSidebar() }
        else if asksUnsubscribe { cancelUnsubscribe() }
        else if settings != nil { closeSettings() }
        else if !marked.isEmpty { clearMarks() }
        else if search != nil { closeSearch() }
        else if threadInFront || company != nil && cursor != nil { back() }
        else if toast != nil { dismissToast() }
    }

    /// The link format is Gmail's web UI, not the API.
    public func openInGmail() {
        guard let cursor, !cursor.isBundle, let account = accounts.first(where: { $0.id == cursor.accountID }),
              account.capabilities.contains(.webLink),
              let user = account.email.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "https://mail.google.com/mail/u/?authuser=\(user)#\(bin == .trash ? "trash" : bin == .spam ? "spam" : "all")/\(cursor.threadID)")
        else { return }
        onEffect(.open(url))
    }
}
