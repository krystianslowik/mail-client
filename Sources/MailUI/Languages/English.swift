import MailCore
import Foundation

struct English: Strings {
    let settings = "Settings"
    let general = "General"
    let reading = "Reading"
    let shortcuts = "Shortcuts"
    let languageLabel = "Language"
    let openMailAsLabel = "Open mail as"
    let textMode = "Text"
    let autoHint = "Auto: unformatted mail as text"
    let nextThread = "Next thread"
    let previousThread = "Previous thread"
    let openThread = "Open thread"
    let back = "Back"
    let inbox = "Inbox"
    let drafts = "Drafts"
    let sent = "Sent"
    let search = "Search"
    let searchMail = "Search mail"
    let labels = "Labels"
    let folders = "Folders"
    let all = "All"
    let showLess = "Show less"
    let showMore = "Show more"

    let noAccountsHint = "No accounts. Add one from the menu or with ⌘K."
    let searchHint = "Type a name, subject or a word from the text"
    let searchGmail = "Search all of Gmail"
    let searchingGmail = "Searching Gmail…"
    let searchServer = "Search on the server"
    let searchingServer = "Searching the server…"
    let serverSearchFailed = "Server search failed. Try again"
    let serverUnchanged = "Nothing changes on the server"
    let gmailSearchFailed = "Gmail search failed. Try again"
    let noResults = "No results. Try another word."
    let downloading = "Downloading mail…"

    let me = "Me"
    let meRecipient = "me"
    let yesterday = "yesterday"

    let pushRejected = "The mail server rejected the change. Restored the server state."
    let commands = "Commands"
    let moveToFolder = "Move to folder"
    let archive = "Archive"
    let mark = "Select"
    let expandThread = "Expand or collapse thread"
    let undo = "Undo"
    let toggleSidebar = "Show or hide sidebar"
    let openInGmail = "Open in Gmail"
    let refresh = "Refresh"
    let addAccount = "Add account"
    let allAccountsCommand = "Account: All"
    let commandOrName = "Command or name"
    let typeToCreate = "Type a name to create one."

    let noAccounts = "no accounts"
    let commandsButton = "Commands (⌘K)"
    let sidebarButton = "Sidebar ([)"
    let treatAsLabel = "Treat as label"
    let openBundle = "Open bundle"
    let closeBundle = "Close bundle"
    let stopBundling = "Stop bundling this sender"
    let copyAddress = "Copy address"
    let ruleFor = "New rule for this label…"
    func selectedCount(_ count: Int) -> String { "\(count) selected" }
    func archiveAll(_ count: Int) -> String { "Archive all \(count)" }
    let treatAsFolder = "Treat as folder"
    let signIn = "Sign in"
    let cancel = "Cancel"
    let threads = "Threads"

    let list = "List"
    let folder = "Folder"
    let noSubject = "(no subject)"
    let selectedHelp = "`E` archives, `V` moves to a folder, `L` sets labels, `Esc` cancels."
    func unfilled(_ what: String) -> String { "Not filled in: \(what). Send?" }
    let markAllRead = "Mark all read"
    let draft = "Draft"
    let loadingBody = "Loading…"
    let imagesBlocked = "Remote images are blocked."
    let viewAsText = "Show as text"
    let viewOriginal = "Show original"
    let showImages = "Show here"

    let newMessage = "New message"
    let reply = "Reply"
    let replyAll = "Reply all"
    let forward = "Forward"
    let send = "Send"
    let attach = "Attach"
    let close = "Close"
    let discard = "Discard"
    let fromLabel = "From"
    let toLabel = "To"
    let ccLabel = "Cc"
    let bccLabel = "Bcc"
    let subjectLabel = "Subject"
    let noRecipient = "Add a recipient"
    let tooLarge = "Attachments are limited to 25 MB"
    let noFolders = "Folders cannot be attached"
    let pastedImage = "image"
    let checkSent = "check Sent before sending again"
    let editDraft = "Edit draft"
    let removeFile = "Remove"
    let quoteIncluded = "Quoted text is included below"
    let menuUndo = "Undo"
    let menuRedo = "Redo"
    func sendingIn(_ seconds: Int) -> String { "Sending in \(seconds) s" }
    func notSent(_ reason: String) -> String { "Not sent: \(reason)" }
    func badAddress(_ text: String) -> String { "Not an address: \(text)" }
    func wrote(date: String, name: String) -> String { "On \(date), \(name) wrote:" }
    func forwardHeader(from: String, date: String, subject: String, to: String) -> String {
        "---------- Forwarded message ----------\nFrom: \(from)\nDate: \(date)\nSubject: \(subject)\nTo: \(to)"
    }

    let unsubscribe = "Unsubscribe"
    func unsubscribeQuestion(_ sender: String) -> String { "Unsubscribe from \(sender)?" }
    func unsubscribeVia(_ target: String) -> String { "Through \(target)" }
    let keepSubscription = "Cancel"
    let unsubscribed = "Unsubscribe request sent"
    let unsubscribeFailed = "Could not unsubscribe"
    let showQuoted = "Show quoted text"
    let hideQuoted = "Hide quoted text"
    let saveToDownloads = "Save to Downloads"
    let open = "Open"
    let downloadFailed = "Could not download the file"
    let notificationsLabel = "Notify about new mail"
    let on = "On"
    let off = "Off"
    func newMessages(_ count: Int) -> String { "\(count) new messages" }

    let accountsTitle = "Accounts"
    let labelsTitle = "Folders and labels"
    let writing = "Writing"
    let dataTitle = "Local data"
    let synced = "synced"
    let signedOutState = "signed out"
    let edit = "Edit"
    let nameOnRail = "Name in the sidebar"
    let colorLabel = "Color"
    let symbolLabel = "Symbol"
    let removeFromMac = "Remove from this Mac"
    let removeAccount = "Remove account…"
    let gmailUnchanged = "Nothing changes in Gmail"
    let removeConfirm = "Drafts that were not uploaded are lost."
    let remove = "Remove"
    let folderHint = "A thread has at most one folder and any number of labels."
    let newFolder = "New folder"
    let newLabel = "New label"
    let labelKind = "Label"
    let create_ = "Create"
    let undoTime = "Time to undo a send"
    let defaultSender = "New mail from"
    let currentAccount = "first account"
    let signatureLabel = "Signature"
    let importSignature = "Import from Gmail"
    let noGmailSignature = "No signature in Gmail"
    let signatureFailed = "Could not read the Gmail signature"
    let quoteSetting = "Quote the previous message"
    let remoteImagesLabel = "Remote images"
    let block = "Block"
    let show = "Show"
    let imagesWarning = "The sender sees the open and your IP"
    let afterArchiveLabel = "After archiving show"
    let nextChoice = "Next"
    let previousChoice = "Previous"
    let listChoice = "List"
    let databaseOnMac = "Database on this Mac"
    let fileVaultOnly = "Only FileVault encrypts it"
    let showInFinder = "Show in Finder"
    let downloadAgain = "Download everything again"
    let rebuildButton = "Download…"
    func removeQuestion(_ account: String) -> String { "Remove \(account)?" }

    let addGmail = "Add your mail account"
    let loginInBrowser = "Sign-in opens in your browser."
    let signInGoogle = "Sign in with Google"
    let signInMicrosoft = "Sign in with Microsoft"
    let addMicrosoftAccount = "Add Microsoft account"
    let microsoftMissing = "Microsoft sign-in is not configured"
    let microsoftFinishInBrowser = "Finish signing in there. If it says an administrator must approve, ask them, then try again."
    let microsoftAdminConsent = "Your organisation requires an administrator to approve this app. Send them its client ID, then try again."
    let waitingBrowser = "Waiting for the browser"
    let finishInBrowser = "Finish signing in there."
    let openAgain = "Open again"
    let tryAgain = "Try again"
    let copyDetails = "Copy details"

    let reviewTitle = "To review"
    let yes = "Yes"
    let no = "No"
    let noneOfThem = "None"
    let aiSection = "AI"
    let aiInRules = "AI for this account"
    let aiSends = "Mail text goes to Anthropic."
    let providerLabel = "Provider"
    let apiKeyLabel = "API key"
    let keySaved = "In the Keychain"
    let keyMissing = "None"
    let addKey = "Add"
    let changeKey = "Change"
    let monthlyLimit = "Monthly limit (USD)"
    let modelLabel = "Model"
    let effortLabel = "Effort"
    let answerYesNo = "Yes / no"
    let answerList = "From a list"
    let questionHint = "Your question about the mail"
    let optionsHint = "Choices, separated by commas"
    let aiRuleNote = "Unsure goes to review. Only accounts with AI on."
    let choiceHint = "{ai} in a name is the chosen option."
    let asking = "Asking…"
    let changeRule = "Edit rule"
    let aiNeedsKey = "Add an API key in Settings, AI."
    let aiKeyRejected = "The API key was rejected."
    let aiLimitReached = "Monthly AI limit reached."
    let aiBusy = "The model did not answer. Try again."
    let keyTitle = "Anthropic API key"
    let cancelChoice = "Cancel"
    let yesKey: Character = "y"
    let noKey: Character = "n"
    func notSure(_ rule: String) -> String { "“\(rule)” is not sure" }
    func spentThisMonth(_ dollars: String) -> String { "This month: \(dollars) USD" }
    func aiFailed(_ detail: String) -> String { "AI: \(detail)" }
    let agentEdited = "Changed by the agent. Read it before sending."
    let agentTitle = "Agent (MCP)"
    let agentNote = "An agent on this Mac can read mail and write drafts. It cannot send."
    let serverLabel = "Server"
    let serverOn = "Running"
    let serverOff = "Off"
    let serverPortBusy = "Port is taken by another app"
    let copySetup = "Copy setup command"
    let newToken = "New token"
    let activityLabel = "Recent activity"
    let remindMe = "Remind if no reply"
    let remindButton = "Remind me"
    let followUpsTitle = "Waiting"
    let looseEndsTitle = "Loose ends"
    let unreadState = "Unread"
    let markedState = "Selected"
    let pickSender = "Send from"
    let pickAccount = "Switch account"
    let proposesReplies = "Write replies ahead"
    let proposesRepliesHint = "For mail from people you have written to. Uses the writing model. Nothing is sent."
    let replyReady = "Reply ready"
    let readReply = "Read reply"
    let proposedNote = "Written by AI. Read it before you send it."
    let unchangedProposal = "The AI text is unchanged. Send?"
    let startEmpty = "Remove the AI text"
    let promised = "You promised"
    let brief = "Brief"
    let briefing = "Reading the mail…"
    let notesTitle = "Notes"
    let renameLabel = "Rename"
    let deleteLabel = "Delete"
    let keepLabel = "Keep"
    let deleteLabelForGood = "Delete for good"
    func renameTo(_ name: String) -> String { "Rename to \(name)" }
    func labelTaken(_ name: String) -> String { "\(name) already exists" }
    func labelRenamed(_ name: String) -> String { "Renamed to \(name)" }
    func labelDeleted(_ name: String) -> String { "\(name) deleted" }
    func rulesGoOff(_ count: Int) -> String { count == 1 ? "1 rule goes off." : "\(count) rules go off." }
    func deleteLabelQuestion(_ name: String) -> String { "Delete \(name)?" }
    func deleteLabelNote(_ threads: Int) -> String { "\(threads == 1 ? "1 thread loses" : "\(threads) threads lose") it, in Gmail too. No undo." }
    let typeNewName = "Type a new name"
    func labelEditFailed(_ name: String, _ error: String) -> String { "Could not change \(name): \(error)" }
    let tidyTitle = "Clean up"
    let tidyKeeps = "Starred mail, drafts, loose ends and mail you wait on stay. Nothing is deleted."
    let olderThan = "Older than"
    let tidyOnce = "Move them out of the inbox"
    let tidyByItself = "Archive automated mail after"
    let tidyByItselfHint = "Newsletters, notifications, receipts. Mail from people stays."
    let whoFills = "Who fills the inbox"
    let always = "Always"
    let alwaysHint = "Archive now and from now on"
    let nothingToTidy = "Nothing to clean up"
    func days(_ count: Int) -> String { count == 7 ? "1 week" : count == 30 ? "1 month" : count == 90 ? "3 months" : "\(count) days" }
    func archiveCount(_ count: String) -> String { "Archive \(count)" }
    func inboxHolds(_ shown: String, _ count: Int) -> String { "\(shown) \(count == 1 ? "thread" : "threads") in the inbox" }
    func tidyRunning(_ done: String, _ total: String) -> String { "Archiving: \(done) of \(total)" }
    let readsMail = "Read new mail for loose ends"
    let readsMailHint = "Every new mail except newsletters is sent"
    let companies = "Companies"
    let otherThreads = "Everything else"
    let noCompany = "No company in this thread"
    let companyOfThread = "Everything with this company"
    let pin = "Pin to top"
    let unpin = "Unpin"
    let hideCompany = "Hide from sidebar"
    let peopleTitle = "People"
    let filesTitle = "Files"
    let noFiles = "No files yet"
    func allFrom(_ company: String) -> String { "Everything with \(company)" }
    func companyHidden(_ company: String) -> String { "\(company) hidden" }
    let nothingLoose = "Nothing left open."
    let finish = "Done with it"
    let dueSoon = "Due soon"
    let yourTurn = "Your turn"
    let noAnswer = "No answer"
    let dueLater = "Later"
    let dueToday = "Due today"
    let dueTomorrow = "Due tomorrow"
    func dueOn(_ day: String) -> String { "Due \(day)" }
    func overdue(_ day: String) -> String { "Overdue since \(day)" }
    func staysOpen(_ due: String) -> String { "Still open: \(due)" }
    func finished(_ count: Int) -> String { count == 1 ? "Done" : "\(count) done" }
    let noReplyYet = "No reply yet"
    let stopWaiting = "Stop waiting"
    let stoppedWaiting = "No longer waiting"
    let writeFollowUp = "Write follow-up"
    let waitLonger = "Wait longer"
    let waitingForAny = "Waiting for: the recipients"
    let nobodyToWaitFor = "Nobody to wait for"
    let typeDays = "Working days, or 12.01 9:00"
    let followUpTemplate = "Hi,\n\njust following up on my last message."
    let followUpWish = "A short, polite follow-up: there has been no reply to my last message."
    func workingDays(_ count: Int) -> String { count == 1 ? "1 working day" : "\(count) working days" }
    func weeks(_ count: Int) -> String { count == 1 ? "1 week" : "\(count) weeks" }
    func remindAfter(_ delay: String) -> String { "Remind: \(delay)" }
    func waitingUntil(_ when: String) -> String { "Waiting until \(when)" }
    func waitingFor(_ who: String) -> String { "Waiting for \(who)" }
    func waitingOnlyFor(_ who: String) -> String { "Waiting for: \(who)" }
    let snooze = "Snooze"
    let snoozeUntil = "Snooze until"
    let sendLater = "Send later"
    let laterToday = "Later today"
    let tomorrow = "tomorrow"
    let thisWeekend = "This weekend"
    let nextWeek = "Next week"
    let otherTime = "Other time…"
    let typeTime = "14:00 or 12.01 9:00"
    let appMustRun = "Goes out only while the app is running"
    let snoozedTitle = "Snoozed"
    let scheduledTitle = "Scheduled"
    let changeTime = "Change time"
    let sendNow = "Send now"
    let editScheduled = "Edit"
    let bringBack = "Move to inbox"
    let sendMissed = "its time passed while the app was closed"
    func snoozedUntil(_ when: String) -> String { "Snoozed until \(when)" }
    func scheduledFor(_ when: String) -> String { "Will be sent \(when)" }
    func movedToInbox(_ count: Int) -> String { "Moved to inbox" }
    let summarize = "Summarize"
    let summarizing = "Summarizing…"
    let writeWithAI = "Write with AI"
    let undoRewrite = "Undo rewrite"
    let writingTitle = "Writing instructions"
    let writingHint = "Sent with every draft the model writes: tone, language, how you sign off."
    let skillsTitle = "Skills"
    let skillsHint = "In Write with AI type `/name`. On text you have already written a skill rewrites it. Of an imported SKILL.md only the text is used."
    let skillNew = "New skill"
    let skillImport = "Import SKILL.md…"
    let skillNewName = "skill"
    let skillName = "Skill name"
    let skillInstructions = "Instructions"
    let wishHint = "What should it say?  / for a skill"
    let proposeReply = "Propose a reply"
    let write = "Write"
    let modelWriting = "Writing…"
    let rulesModel = "Rules"
    let writeModelTitle = "Drafts and summaries"
    let workerTitle = "Worker"
    let workerNote = "Snoozes and later sends while this Mac is off. It gets ids and times, not mail text."
    let workerAddressLabel = "Address"
    let workerSecretLabel = "Secret"
    let workerCheck = "Check"
    let workerUnchecked = "Not checked"
    let workerReachable = "Answers"
    let workerNoToken = "The worker has no token for this account"
    let workerKeepsIt = "The worker did not give it back"
    let heldByWorker = "The worker will send it"
    let workerSilentNote = "The worker has not confirmed. Check Sent: it may have gone out."
    let takeBackAnyway = "Back to draft"
    let swipeRightLabel = "Swipe right"
    let swipeLeftLabel = "Swipe left"
    let trashAction = "Trash"
    let trashTitle = "Trash"
    let spamTitle = "Spam"
    let reportSpam = "Report spam"
    let restore = "Restore"
    let notSpam = "Not spam"
    let starredTitle = "Starred"
    let allMail = "All mail"
    let star = "Star"
    let unstar = "Remove star"
    let moreActions = "More"
    func trashed(_ count: Int) -> String { count == 1 ? "Moved to trash" : "Moved to trash: \(count)" }
    func reportedSpam(_ count: Int) -> String { count == 1 ? "Reported as spam" : "Reported as spam: \(count)" }
    func restored(_ count: Int) -> String { count == 1 ? "Restored" : "Restored: \(count)" }
    func starred(_ count: Int) -> String { count == 1 ? "Starred" : "Starred: \(count)" }
    func unstarred(_ count: Int) -> String { count == 1 ? "Star removed" : "Star removed: \(count)" }
    let readToggle = "Read or unread"
    let markRead = "Read"
    let markUnread = "Unread"
    let nothing = "Nothing"
    func markedRead(_ count: Int) -> String { count == 1 ? "Marked read" : "Marked read: \(count)" }
    func markedUnread(_ count: Int) -> String { count == 1 ? "Marked unread" : "Marked unread: \(count)" }
    let senderIconsLabel = "Company icons"
    let senderIconsNote = "DuckDuckGo learns the domains you get mail from"
    let photosLabel = "Colleague photos"
    let photosNote = "From your Google Workspace directory"
    let photosAsking = "Waiting for the browser"
    let photosShown = "On"
    let turnOn = "Turn on"
    let turnOff = "Turn off"
    func photoProblem(_ problem: PhotoProblem) -> String {
        switch problem {
        case .consumer: "Only for Google Workspace accounts"
        case .refused: "Permission not given"
        case .blocked: "Blocked by your administrator"
        case .apiDisabled: "People API is off in the Cloud project"
        case .noDirectory: "The directory is not shared"
        case .wrongAccount: "Another account was chosen"
        case .expired: "Permission expired"
        case .unreachable: "Google could not be reached"
        }
    }
    let rulesTitle = "Rules"
    let splitsTitle = "Splits"
    let newSplit = "New"
    let newRule = "New"
    let expandBundle = "Expand bundle"
    let bundleSender = "Bundle this sender"
    let unbundleSender = "Stop bundling this sender"
    let cannotBundle = "Only automated mail can be bundled"
    let bundleTitle = "Bundle these?"
    let bundleYes = "Bundle"
    let bundleHelp = "`Space` opens it. `E` archives all, `U` marks all read."
    func bundled(_ name: String) -> String { "Bundling \(name)" }
    func unbundled(_ name: String) -> String { "No longer bundling \(name)" }
    func bundleOffer(_ name: String) -> String { "Show mail from \(name) as one row" }
    func bundleCount(_ count: Int) -> String { "Threads: \(count)" }
    func bundleRow(_ name: String, _ count: Int, open: Bool) -> String {
        "\(name), bundle of \(count), \(open ? "expanded" : "collapsed")"
    }
    let habitTitle = "Make this a rule?"
    func habitFolder(_ who: String, _ name: String) -> String { "From now on, move mail from \(who) to \(name)" }
    func habitLabel(_ who: String, _ name: String) -> String { "From now on, label mail from \(who): \(name)" }
    func habitArchive(_ who: String) -> String { "From now on, archive mail from \(who) on arrival" }
    let habitCreate = "Create"
    let habitLater = "Not now"
    let habitNever = "Never for this sender"
    let habitCreated = "Rule created"
    let ruleFromThread = "Create rule from this thread"
    let nameLabel = "Name"
    let symbolTitle = "Symbol"
    let onTop = "At the top of the sidebar"
    let showWhen = "Show when"
    let ifLabel = "If"
    let thenLabel = "Then"
    let matchAll = "all"
    let matchAny = "any"
    let addCondition = "Condition"
    let addAction = "Action"
    let save = "Save"
    let deleteSplit = "Delete split"
    let deleteRule = "Delete rule"
    let moveUp = "Move up"
    let moveDown = "Move down"
    let splitNote = "A split moves nothing."
    let rulesNote = "Rules run from the top."
    let restSplit = "Other"
    let newsletterSplit = "Newsletters"
    let notificationSplit = "Notifications"
    let internalSplit = "Internal"
    let everyAccount = "Every account"
    let tryRule = "Check"
    let whyTitle = "Why is this here"
    let openRule = "Open rule"
    let undoRule = "Undo rule"
    let byYou = "you"
    let inGmail = "on the server"
    let keptFolder = "kept the folder set by hand"
    let incompleteRule = "Add a name, a condition and an action"
    let emptyRules = "No rules yet"
    let ruleOff = "off"
    let untitled = "Untitled"
    func conditionName(_ field: Condition.Field) -> String {
        switch field {
        case .from: "sender contains"
        case .fromAddress: "sender address is"
        case .fromDomain: "sender domain is"
        case .to: "recipient contains"
        case .toMe: "sent to me"
        case .subject: "subject contains"
        case .body: "body contains"
        case .attachment: "has attachment"
        case .list: "is a mailing list"
        case .automated: "is automated"
        case .label: "label"
        case .ai: "AI question"
        case .internalOnly: "everyone is internal"
        }
    }
    func actionName(_ kind: RuleAction.Kind) -> String {
        switch kind {
        case .addLabel: "add label"
        case .moveToFolder: "move to folder"
        case .archive: "archive"
        case .markRead: "mark as read"
        }
    }
    func trialResult(_ matches: Int, checked: Int, unknown: Int) -> String { "Matches \(matches) of \(checked) checked" + (unknown > 0 ? ", \(unknown) unknown" : "") }
    func applyToOld(_ count: Int) -> String { "Apply to matches (\(count))" }
    func ruleApplied(_ count: Int) -> String { "Rule applied: \(count)" }
    func ruleLine(_ name: String) -> String { "rule \"\(name)\"" }
    func changeAdded(_ names: String) -> String { "added \(names)" }
    func changeRemoved(_ names: String) -> String { "removed \(names)" }
    let leftInbox = "archived"
    let backInInbox = "back in the inbox"

    let filesPending = "Attachments are still downloading"
    let awaitedFiles = "Downloading attachments…"

    let bodyFailed = "Could not download the message. Check the connection."
    let demoTitle = "Demo mode"
    let demoText = "Run without --demo to add an account."
    let oauthMissing = "OAuth is not configured"
    func oauthUnreadable(_ path: String) -> String { "Cannot read \(path). It takes the file of a Desktop app client." }
    let loginFailed = "Sign-in failed"
    let loginDone = "You can close this tab and go back to the app."

    // IMAP sign-in.
    let imapOther = "Other account (IMAP)"
    let menuAddIMAP = "Add IMAP account…"
    let imapTitle = "Add an IMAP account"
    let imapNote = "Mail is read with IMAP and sent with SMTP, always encrypted."
    let imapLabelsLocal = "Labels of IMAP accounts stay on this Mac: the server does not have them."
    let imapEmail = "Email address"
    let imapPassword = "Password"
    let imapUser = "User name"
    let imapIncoming = "IMAP server"
    let imapOutgoing = "SMTP server"
    let imapPort = "Port"
    let imapSecurity = "Encryption"
    let imapSMTPPassword = "SMTP password"
    let imapIfDifferent = "only if different"
    let imapMicrosoft = "Microsoft accounts do not take a password here. Use the Exchange sign-in."
    let imapNotAddress = "This is not an email address"
    let imapOtherKind = "This address is already added another way. Remove that account first."
    let imapRefused = "The server refused the user name or password"
    let imapChecking = "Checking…"
    let imapFoldersNote = "The server does not say which folder is which. Check these."
    let imapNoFolder = "None"
    let imapNewFolder = "Create one"
    let imapSpam = "Spam"
    let imapTrash = "Trash"
    let imapAdd = "Add account"
    func imapFailed(_ reason: String) -> String { "Could not connect. \(reason)" }

    let menuAddAccount = "Add Account…"
    let menuHide = "Hide"
    let menuQuit = "Quit"
    let menuEdit = "Edit"
    let menuCut = "Cut"
    let menuCopy = "Copy"
    let menuPaste = "Paste"
    let menuSelectAll = "Select All"
    let menuWindow = "Window"
    let menuMinimize = "Minimize"
    let menuClose = "Close"
    let menuFile = "File"
    let menuMessage = "Message"
    let menuView = "View"
    let menuGo = "Go"
    let menuHelp = "Help"
    let menuMainWindow = "Main Window"
    let keyboardShortcuts = "Keyboard shortcuts"
    let snippetsTitle = "Snippets"
    let snippetName = "Snippet name"
    let snippetBody = "Text"
    let snippetNew = "New snippet"
    let snippetMyName = "My name"
    let snippetHint = "Type `;name` or press `⌘K` in a message. {first_name} {company} {domain} {my_name} {date} {field:…} {cursor}. Keys: `N` new, `J` `K` choose, `↩` edit, `⌫` delete, `Z` restore."
    let saveSelection = "Save selection as snippet"
    let editSnippets = "Edit snippets"
    let snippetDeleted = "Snippet deleted. Z restores it."
    let nextBlank = "Next blank"
    let noAttachment = "No file attached. Send?"
    func agentAdded(_ who: String) -> String { "An agent added \(who). Send?" }
    func newToThread(_ who: String) -> String { "\(who) is new to this thread. Send?" }
    func forwardOutside(_ who: String) -> String { "Forwarding to \(who). Send?" }
    func severalCompanies(_ who: String) -> String { "Different companies: \(who). Send?" }
    let backToMessage = "Back to message"
    let sendAnyway = "Send anyway"
    let sendLaterAnyway = "Pick a time anyway"
    func fillIn(_ names: String) -> String { "Fill in: \(names)" }
    func saveSnippet(_ name: String) -> String { "Save as ;\(name)" }
    func replaceSnippet(_ name: String) -> String { "Replace ;\(name)" }
    func snippetSaved(_ name: String) -> String { "Saved ;\(name)" }
    let dockBadgeLabel = "Unread count in the Dock"

    let inviteNew = "New invitation"
    let inviteUpdated = "Updated"
    let inviteCancelled = "Cancelled"
    let inviteEvent = "Event"
    let allDay = "all day"
    let repeatsSomehow = "Repeats"
    let oneOccurrence = "One date of a series"
    let answerYes = "Yes"
    let answerMaybe = "Maybe"
    let answerNo = "No"
    let joinMeeting = "Join"
    let answerInGmail = "Answer in Gmail"
    let opensGoogleCalendar = "An answer opens Google Calendar."
    let showInviteMail = "Show original"
    let hideInviteMail = "Hide original"
    func inviteProposed(_ name: String) -> String { "\(name) proposes a new time" }
    func changedTime(_ old: String, _ new: String) -> String { "Time: \(old) → \(new)" }
    func changedPlace(_ old: String, _ new: String) -> String {
        "Place: \(old.isEmpty ? "none" : old) → \(new.isEmpty ? "none" : new)"
    }
    func changedTitle(_ old: String, _ new: String) -> String { "Title: \(old) → \(new)" }
    func callLinkChanged(_ service: String) -> String { service.isEmpty ? "Call link changed" : "\(service) link changed" }
    func callLinkAdded(_ service: String) -> String { service.isEmpty ? "Call link added" : "\(service) link added" }
    func callLinkRemoved(_ service: String) -> String { service.isEmpty ? "Call link removed" : "\(service) link removed" }
    func guestsAdded(_ names: String) -> String { "Added: \(names)" }
    func guestsRemoved(_ names: String) -> String { "Removed: \(names)" }
    func inviteReply(_ name: String, status: String) -> String {
        switch status {
        case "ACCEPTED": "\(name) accepted"
        case "DECLINED": "\(name) declined"
        case "TENTATIVE": "\(name) said maybe"
        default: "\(name) replied"
        }
    }
    func yourAnswer(_ status: String) -> String {
        "Your answer: " + (status == "ACCEPTED" ? "yes" : status == "DECLINED" ? "no" : "maybe")
    }
    func organizedBy(_ name: String) -> String { "Organizer: \(name)" }
    func guests(_ names: String, more: Int) -> String { "Guests: \(names)" + (more > 0 ? " and \(more) more" : "") }
    func repeats(_ rule: Recurrence) -> String {
        let n = rule.interval
        var result = switch rule.frequency {
        case .daily: n == 1 ? "Daily" : "Every \(n) days"
        case .weekly: n == 1 ? "Weekly" : "Every \(n) weeks"
        case .monthly: n == 1 ? "Monthly" : "Every \(n) months"
        case .yearly: n == 1 ? "Yearly" : "Every \(n) years"
        }
        if !rule.weekdays.isEmpty { result += " on " + rule.weekdays.map(weekday).joined(separator: ", ") }
        if let count = rule.count { result += count == 1 ? ", once" : ", \(count) times" }
        if let until = rule.until { result += ", until " + fullDate(until.day!, until.month!, until.year!) }
        return result
    }

    func nothingIn(_ title: String) -> String { "Nothing waiting in \(title)" }
    func to(_ names: String) -> String { "to \(names)" }
    func cc(_ names: String) -> String { "cc \(names)" }
    func messages(_ count: Int) -> String { count == 1 ? "1 message" : "\(count) messages" }
    func earlierMessages(_ count: Int) -> String { count == 1 ? "1 earlier message" : "\(count) earlier messages" }
    func accountsTogether(_ count: Int) -> String { count == 1 ? "1 account" : "\(count) accounts" }
    func account(_ name: String) -> String { "account \(name)" }
    func accountNamed(_ name: String) -> String { "Account \(name)" }
    func accountCommand(_ name: String) -> String { "Account: \(name)" }
    func signedOut(_ name: String) -> String { "Signed out\n\(name)" }
    func signedOutTip(_ name: String) -> String { "\(name): signed out" }
    func moreRows(_ count: Int) -> String { "\(count) more" }
    func collapse(_ name: String) -> String { "Collapse \(name)" }
    func databaseError(_ error: String) -> String { "Database error: \(error)" }
    func syncing(_ count: Int) -> String { "Syncing: \(count). Search is complete when this ends." }
    func archived(_ count: Int) -> String { "Archived: \(count)" }
    func moved(to name: String, _ count: Int) -> String { "Moved to \(name): \(count)" }
    func added(_ name: String, _ count: Int) -> String { "Added \(name): \(count)" }
    func removed(_ name: String, _ count: Int) -> String { "Removed \(name): \(count)" }
    func openMailAs(_ mode: ReadingMode) -> String {
        switch mode {
        case .auto: "Open mail as: Auto"
        case .html: "Open mail as: HTML"
        case .text: "Open mail as: Text"
        }
    }
    func goTo(_ title: String) -> String { "Go to \(title)" }
    func searchFor(_ query: String) -> String { "Search mail: \(query)" }
    func create(_ name: String) -> String { "Create “\(name)”" }
    func selected(_ count: Int) -> String { "Selected: \(count)" }
    func inManyFolders(_ count: Int) -> String { "This thread is in \(count) folders. Pick one (V)." }
    func syncFailed(_ account: String, _ error: String) -> String { "\(account): sync failed (\(error))" }
    func labelFailed(_ name: String, _ error: String) -> String { "Could not create label \(name): \(error)" }
    func cannotRead(_ name: String) -> String { "Could not read \(name)" }
    func createFile(_ path: String) -> String { "Create \(path) as described in the README." }
    func dayMonth(_ day: Int, _ month: Int) -> String { "\(["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][month - 1]) \(day)" }
    func fullDate(_ day: Int, _ month: Int, _ year: Int) -> String { "\(dayMonth(day, month)), \(year)" }
    func weekday(_ number: Int) -> String { ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][number - 1] }
}
