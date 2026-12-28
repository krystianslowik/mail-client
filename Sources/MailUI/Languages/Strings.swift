import Foundation
import MailCore

/// Every text the app shows. A language that misses one does not compile.
public protocol Strings: Sendable {
    var settings: String { get }
    var general: String { get }
    var reading: String { get }
    var shortcuts: String { get }
    var languageLabel: String { get }
    var openMailAsLabel: String { get }
    var textMode: String { get }
    var autoHint: String { get }
    var nextThread: String { get }
    var previousThread: String { get }
    var openThread: String { get }
    var back: String { get }
    var inbox: String { get }
    var drafts: String { get }
    var sent: String { get }
    var search: String { get }
    var searchMail: String { get }
    var labels: String { get }
    var folders: String { get }
    var all: String { get }
    var showLess: String { get }
    var showMore: String { get }

    var noAccountsHint: String { get }
    var searchHint: String { get }
    var noResults: String { get }
    var downloading: String { get }

    var me: String { get }
    var meRecipient: String { get }
    var yesterday: String { get }

    var pushRejected: String { get }
    var commands: String { get }
    var moveToFolder: String { get }
    var archive: String { get }
    var mark: String { get }
    var expandThread: String { get }
    var undo: String { get }
    var toggleSidebar: String { get }
    var openInGmail: String { get }
    var refresh: String { get }
    var addAccount: String { get }
    var allAccountsCommand: String { get }
    var commandOrName: String { get }
    var typeToCreate: String { get }

    var noAccounts: String { get }
    var commandsButton: String { get }
    var sidebarButton: String { get }
    var treatAsLabel: String { get }
    var treatAsFolder: String { get }
    var signIn: String { get }
    var cancel: String { get }
    var threads: String { get }

    var list: String { get }
    var folder: String { get }
    var noSubject: String { get }
    var selectedHelp: String { get }
    var draft: String { get }
    var loadingBody: String { get }
    var imagesBlocked: String { get }
    var viewAsText: String { get }
    var viewOriginal: String { get }
    var showImages: String { get }

    var newMessage: String { get }
    var reply: String { get }
    var replyAll: String { get }
    var forward: String { get }
    var send: String { get }
    var attach: String { get }
    var close: String { get }
    var discard: String { get }
    var fromLabel: String { get }
    var toLabel: String { get }
    var ccLabel: String { get }
    var bccLabel: String { get }
    var subjectLabel: String { get }
    var noRecipient: String { get }
    var tooLarge: String { get }
    var checkSent: String { get }
    var editDraft: String { get }
    var removeFile: String { get }
    var quoteIncluded: String { get }
    var menuUndo: String { get }
    var menuRedo: String { get }
    func sendingIn(_ seconds: Int) -> String
    func notSent(_ reason: String) -> String
    func badAddress(_ text: String) -> String
    func wrote(date: String, name: String) -> String
    func forwardHeader(from: String, date: String, subject: String, to: String) -> String

    var saveToDownloads: String { get }
    var open: String { get }
    var downloadFailed: String { get }
    var notificationsLabel: String { get }
    var on: String { get }
    var off: String { get }
    func newMessages(_ count: Int) -> String

    var accountsTitle: String { get }
    var labelsTitle: String { get }
    var writing: String { get }
    var dataTitle: String { get }
    var synced: String { get }
    var signedOutState: String { get }
    var edit: String { get }
    var nameOnRail: String { get }
    var colorLabel: String { get }
    var symbolLabel: String { get }
    var removeFromMac: String { get }
    var removeAccount: String { get }
    var gmailUnchanged: String { get }
    var removeConfirm: String { get }
    var remove: String { get }
    var folderHint: String { get }
    var newFolder: String { get }
    var newLabel: String { get }
    var labelKind: String { get }
    var create_: String { get }
    var undoTime: String { get }
    var defaultSender: String { get }
    var currentAccount: String { get }
    var signatureLabel: String { get }
    var quoteSetting: String { get }
    var remoteImagesLabel: String { get }
    var block: String { get }
    var show: String { get }
    var imagesWarning: String { get }
    var afterArchiveLabel: String { get }
    var nextChoice: String { get }
    var previousChoice: String { get }
    var listChoice: String { get }
    var databaseOnMac: String { get }
    var fileVaultOnly: String { get }
    var showInFinder: String { get }
    var downloadAgain: String { get }
    var rebuildButton: String { get }
    func removeQuestion(_ account: String) -> String

    var addGmail: String { get }
    var loginInBrowser: String { get }
    var signInGoogle: String { get }
    var waitingBrowser: String { get }
    var finishInBrowser: String { get }
    var openAgain: String { get }
    var tryAgain: String { get }
    var copyDetails: String { get }

    var reviewTitle: String { get }
    var yes: String { get }
    var no: String { get }
    var noneOfThem: String { get }
    var aiSection: String { get }
    var aiInRules: String { get }
    var aiSends: String { get }
    var providerLabel: String { get }
    var apiKeyLabel: String { get }
    var keySaved: String { get }
    var keyMissing: String { get }
    var addKey: String { get }
    var changeKey: String { get }
    var monthlyLimit: String { get }
    var modelLabel: String { get }
    var effortLabel: String { get }
    var answerYesNo: String { get }
    var answerList: String { get }
    var questionHint: String { get }
    var optionsHint: String { get }
    var aiRuleNote: String { get }
    var choiceHint: String { get }
    var asking: String { get }
    var changeRule: String { get }
    var aiNeedsKey: String { get }
    var aiKeyRejected: String { get }
    var aiLimitReached: String { get }
    var aiBusy: String { get }
    var keyTitle: String { get }
    var cancelChoice: String { get }
    var yesKey: Character { get }
    var noKey: Character { get }
    func notSure(_ rule: String) -> String
    func spentThisMonth(_ dollars: String) -> String
    func aiFailed(_ detail: String) -> String
    var agentEdited: String { get }
    var agentTitle: String { get }
    var agentNote: String { get }
    var serverLabel: String { get }
    var serverOn: String { get }
    var serverOff: String { get }
    var serverPortBusy: String { get }
    var copySetup: String { get }
    var newToken: String { get }
    var activityLabel: String { get }
    var rulesTitle: String { get }
    var splitsTitle: String { get }
    var newSplit: String { get }
    var newRule: String { get }
    var nameLabel: String { get }
    var symbolTitle: String { get }
    var onTop: String { get }
    var showWhen: String { get }
    var ifLabel: String { get }
    var thenLabel: String { get }
    var matchAll: String { get }
    var matchAny: String { get }
    var addCondition: String { get }
    var addAction: String { get }
    var save: String { get }
    var deleteSplit: String { get }
    var deleteRule: String { get }
    var moveUp: String { get }
    var moveDown: String { get }
    var splitNote: String { get }
    var rulesNote: String { get }
    var restSplit: String { get }
    var newsletterSplit: String { get }
    var notificationSplit: String { get }
    var internalSplit: String { get }
    var everyAccount: String { get }
    var tryRule: String { get }
    var whyTitle: String { get }
    var openRule: String { get }
    var undoRule: String { get }
    var byYou: String { get }
    var inGmail: String { get }
    var keptFolder: String { get }
    var incompleteRule: String { get }
    var emptyRules: String { get }
    var ruleOff: String { get }
    var untitled: String { get }
    func conditionName(_ field: Condition.Field) -> String
    func actionName(_ kind: RuleAction.Kind) -> String
    func trialResult(_ matches: Int, checked: Int, unknown: Int) -> String
    func applyToOld(_ count: Int) -> String
    func ruleApplied(_ count: Int) -> String
    func ruleLine(_ name: String) -> String
    func changeAdded(_ names: String) -> String
    func changeRemoved(_ names: String) -> String
    var leftInbox: String { get }
    var backInInbox: String { get }

    var filesPending: String { get }
    var awaitedFiles: String { get }

    var bodyFailed: String { get }
    var demoTitle: String { get }
    var demoText: String { get }
    var oauthMissing: String { get }
    var loginFailed: String { get }
    /// Shown in the browser after signing in.
    var loginDone: String { get }

    var menuAddAccount: String { get }
    var menuHide: String { get }
    var menuQuit: String { get }
    var menuEdit: String { get }
    var menuCut: String { get }
    var menuCopy: String { get }
    var menuPaste: String { get }
    var menuSelectAll: String { get }
    var menuWindow: String { get }
    var menuMinimize: String { get }
    var menuClose: String { get }

    func nothingIn(_ title: String) -> String
    func to(_ names: String) -> String
    func cc(_ names: String) -> String
    func messages(_ count: Int) -> String
    func earlierMessages(_ count: Int) -> String
    func accountsTogether(_ count: Int) -> String
    func account(_ name: String) -> String
    func accountNamed(_ name: String) -> String
    func accountCommand(_ name: String) -> String
    func signedOut(_ name: String) -> String
    func signedOutTip(_ name: String) -> String
    func moreRows(_ count: Int) -> String
    func collapse(_ name: String) -> String
    func databaseError(_ error: String) -> String
    func syncing(_ count: Int) -> String
    func archived(_ count: Int) -> String
    func moved(to name: String, _ count: Int) -> String
    func added(_ name: String, _ count: Int) -> String
    func removed(_ name: String, _ count: Int) -> String
    func openMailAs(_ mode: ReadingMode) -> String
    func goTo(_ title: String) -> String
    func searchFor(_ query: String) -> String
    func create(_ name: String) -> String
    func selected(_ count: Int) -> String
    func inManyFolders(_ count: Int) -> String
    func syncFailed(_ account: String, _ error: String) -> String
    func labelFailed(_ name: String, _ error: String) -> String
    func createFile(_ path: String) -> String
    func dayMonth(_ day: Int, _ month: Int) -> String
    func fullDate(_ day: Int, _ month: Int, _ year: Int) -> String
    func weekday(_ number: Int) -> String
}
