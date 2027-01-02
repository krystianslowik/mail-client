import MailCore
import Foundation

struct Polish: Strings {
    let settings = "Ustawienia"
    let general = "Ogólne"
    let reading = "Czytanie"
    let shortcuts = "Skróty"
    let languageLabel = "Język"
    let openMailAsLabel = "Otwieraj maile jako"
    let textMode = "Tekst"
    let autoHint = "Auto: zwykłe maile jako tekst"
    let nextThread = "Następny wątek"
    let previousThread = "Poprzedni wątek"
    let openThread = "Otwórz wątek"
    let back = "Wstecz"
    let inbox = "Odebrane"
    let drafts = "Szkice"
    let sent = "Wysłane"
    let search = "Szukaj"
    let searchMail = "Szukaj w poczcie"
    let labels = "Etykiety"
    let folders = "Foldery"
    let all = "Wszystkie"
    let showLess = "Pokaż mniej"
    let showMore = "Pokaż więcej"

    let noAccountsHint = "Brak kont. Dodaj konto z menu lub przez ⌘K."
    let searchHint = "Wpisz nazwisko, temat albo słowo z treści"
    let searchGmail = "Szukaj w całym Gmailu"
    let searchingGmail = "Szukam w Gmailu…"
    let searchServer = "Szukaj na serwerze"
    let searchingServer = "Szukam na serwerze…"
    let serverSearchFailed = "Serwer nie odpowiedział. Spróbuj ponownie"
    let serverUnchanged = "Na serwerze nic się nie zmienia"
    let gmailSearchFailed = "Gmail nie odpowiedział. Spróbuj ponownie"
    let noResults = "Brak wyników. Spróbuj innego słowa."
    let downloading = "Pobieram pocztę…"

    let me = "Ja"
    let meRecipient = "mnie"
    let yesterday = "wczoraj"

    let pushRejected = "Serwer pocztowy odrzucił zmianę. Przywróciłem stan z serwera."
    let commands = "Polecenia"
    let moveToFolder = "Przenieś do folderu"
    let archive = "Archiwizuj"
    let mark = "Zaznacz"
    let expandThread = "Rozwiń lub zwiń cały wątek"
    let undo = "Cofnij"
    let toggleSidebar = "Pokaż lub ukryj pasek boczny"
    let openInGmail = "Otwórz w Gmailu"
    let refresh = "Odśwież"
    let addAccount = "Dodaj konto"
    let allAccountsCommand = "Konto: Wszystkie"
    let commandOrName = "Polecenie lub nazwa"
    let typeToCreate = "Wpisz nazwę, żeby utworzyć."

    let noAccounts = "brak kont"
    let commandsButton = "Polecenia (⌘K)"
    let sidebarButton = "Pasek boczny ([)"
    let treatAsLabel = "Traktuj jako etykietę"
    let openBundle = "Rozwiń paczkę"
    let closeBundle = "Zwiń paczkę"
    let stopBundling = "Nie łącz tego nadawcy"
    let copyAddress = "Kopiuj adres"
    let ruleFor = "Nowa reguła dla etykiety…"
    func selectedCount(_ count: Int) -> String { "Zaznaczone: \(count)" }
    func archiveAll(_ count: Int) -> String { "Archiwizuj całość (\(count))" }
    let treatAsFolder = "Traktuj jako folder"
    let signIn = "Zaloguj"
    let cancel = "Anuluj"
    let threads = "Wątki"

    let list = "Lista"
    let folder = "Folder"
    let noSubject = "(bez tematu)"
    let selectedHelp = "`E` archiwizuje, `V` przenosi do folderu, `L` ustawia etykiety, `Esc` anuluje."
    func unfilled(_ what: String) -> String { "Niewypełnione: \(what). Wysłać?" }
    let markAllRead = "Oznacz wszystko jako przeczytane"
    let draft = "Szkic"
    let loadingBody = "Pobieram treść…"
    let imagesBlocked = "Zdalne obrazki są zablokowane."
    let viewAsText = "Pokaż jako tekst"
    let viewOriginal = "Pokaż oryginał"
    let showImages = "Pokaż tutaj"

    let newMessage = "Nowa wiadomość"
    let reply = "Odpowiedz"
    let replyAll = "Odpowiedz wszystkim"
    let forward = "Przekaż"
    let send = "Wyślij"
    let attach = "Załącz"
    let close = "Zamknij"
    let discard = "Usuń szkic"
    let fromLabel = "Od"
    let toLabel = "Do"
    let ccLabel = "DW"
    let bccLabel = "UDW"
    let subjectLabel = "Temat"
    let noRecipient = "Dodaj adresata"
    let tooLarge = "Załączniki do 25 MB"
    let noFolders = "Nie można załączyć folderu"
    let pastedImage = "obraz"
    let checkSent = "sprawdź Wysłane przed ponowieniem"
    let editDraft = "Edytuj szkic"
    let removeFile = "Usuń"
    let quoteIncluded = "Cytat zostanie dołączony"
    let menuUndo = "Cofnij"
    let menuRedo = "Ponów"
    func sendingIn(_ seconds: Int) -> String { "Wysyłam za \(seconds) s" }
    func notSent(_ reason: String) -> String { "Nie wysłano: \(reason)" }
    func badAddress(_ text: String) -> String { "To nie adres: \(text)" }
    func wrote(date: String, name: String) -> String { "\(date), \(name) pisze:" }
    func forwardHeader(from: String, date: String, subject: String, to: String) -> String {
        "---------- Wiadomość przekazana ----------\nOd: \(from)\nData: \(date)\nTemat: \(subject)\nDo: \(to)"
    }

    let unsubscribe = "Wypisz się"
    func unsubscribeQuestion(_ sender: String) -> String { "Wypisać się z listy od \(sender)?" }
    func unsubscribeVia(_ target: String) -> String { "Przez \(target)" }
    let keepSubscription = "Anuluj"
    let unsubscribed = "Wysłano prośbę o wypisanie"
    let unsubscribeFailed = "Nie udało się wypisać"
    let showQuoted = "Pokaż cytat"
    let hideQuoted = "Ukryj cytat"
    let saveToDownloads = "Zapisz w Pobranych"
    let open = "Otwórz"
    let downloadFailed = "Nie udało się pobrać pliku"
    let notificationsLabel = "Powiadamiaj o nowej poczcie"
    let on = "Tak"
    let off = "Nie"
    func newMessages(_ count: Int) -> String { "Nowe wiadomości: \(count)" }

    let accountsTitle = "Konta"
    let labelsTitle = "Foldery i etykiety"
    let writing = "Pisanie"
    let dataTitle = "Dane lokalne"
    let synced = "zsynchronizowane"
    let signedOutState = "wylogowane"
    let edit = "Edytuj"
    let nameOnRail = "Nazwa na pasku"
    let colorLabel = "Kolor"
    let symbolLabel = "Symbol"
    let removeFromMac = "Usuń z tego Maca"
    let removeAccount = "Usuń konto…"
    let gmailUnchanged = "W Gmailu nic się nie zmienia"
    let removeConfirm = "Niewysłane na serwer szkice przepadną."
    let remove = "Usuń"
    let folderHint = "Wątek ma najwyżej jeden folder, etykiet dowolnie wiele."
    let newFolder = "Nowy folder"
    let newLabel = "Nowa etykieta"
    let labelKind = "Etykieta"
    let create_ = "Utwórz"
    let undoTime = "Czas na cofnięcie"
    let defaultSender = "Nowe maile z konta"
    let currentAccount = "pierwsze konto"
    let signatureLabel = "Podpis"
    let importSignature = "Pobierz z Gmaila"
    let noGmailSignature = "W Gmailu nie ma podpisu"
    let signatureFailed = "Nie udało się pobrać podpisu z Gmaila"
    let quoteSetting = "Cytuj poprzednią wiadomość"
    let remoteImagesLabel = "Zdalne obrazki"
    let block = "Blokuj"
    let show = "Pokazuj"
    let imagesWarning = "Nadawca zobaczy otwarcie i adres IP"
    let afterArchiveLabel = "Po archiwizacji pokaż"
    let nextChoice = "Następny"
    let previousChoice = "Poprzedni"
    let listChoice = "Listę"
    let databaseOnMac = "Baza na tym Macu"
    let fileVaultOnly = "Szyfruje ją tylko FileVault"
    let showInFinder = "Pokaż w Finderze"
    let downloadAgain = "Pobierz wszystko od nowa"
    let rebuildButton = "Pobierz…"
    func removeQuestion(_ account: String) -> String { "Usunąć \(account)?" }

    let addGmail = "Dodaj konto pocztowe"
    let loginInBrowser = "Logowanie otworzy się w przeglądarce."
    let signInGoogle = "Zaloguj przez Google"
    let signInMicrosoft = "Zaloguj przez Microsoft"
    let addMicrosoftAccount = "Dodaj konto Microsoft"
    let microsoftMissing = "Brak konfiguracji logowania Microsoft"
    let microsoftFinishInBrowser = "Dokończ logowanie w przeglądarce. Jeśli pojawi się prośba o zgodę administratora, poproś o nią i spróbuj ponownie."
    let microsoftAdminConsent = "Twoja organizacja wymaga, żeby tę aplikację zatwierdził administrator. Podaj mu jej client ID i spróbuj ponownie."
    let waitingBrowser = "Czekam na przeglądarkę"
    let finishInBrowser = "Dokończ logowanie w przeglądarce."
    let openAgain = "Otwórz ponownie"
    let tryAgain = "Spróbuj ponownie"
    let copyDetails = "Skopiuj szczegóły"

    let reviewTitle = "Do przejrzenia"
    let yes = "Tak"
    let no = "Nie"
    let noneOfThem = "Żadne"
    let aiSection = "AI"
    let aiInRules = "AI dla konta"
    let aiSends = "Treść maili trafia do Anthropic."
    let providerLabel = "Dostawca"
    let apiKeyLabel = "Klucz API"
    let keySaved = "W pęku kluczy"
    let keyMissing = "Brak"
    let addKey = "Dodaj"
    let changeKey = "Zmień"
    let monthlyLimit = "Limit miesięczny (USD)"
    let modelLabel = "Model"
    let effortLabel = "Effort"
    let answerYesNo = "Tak / nie"
    let answerList = "Z listy"
    let questionHint = "Twoje pytanie o maila"
    let optionsHint = "Opcje po przecinku"
    let aiRuleNote = "Niepewne idzie do przejrzenia. Tylko konta z włączonym AI."
    let choiceHint = "{ai} w nazwie to wybrana opcja."
    let asking = "Pytam…"
    let changeRule = "Zmień regułę"
    let aiNeedsKey = "Dodaj klucz API w Ustawieniach, AI."
    let aiKeyRejected = "Klucz API odrzucony."
    let aiLimitReached = "Miesięczny limit AI wyczerpany."
    let aiBusy = "Model nie odpowiedział. Spróbuj ponownie."
    let keyTitle = "Klucz API Anthropic"
    let cancelChoice = "Anuluj"
    let yesKey: Character = "t"
    let noKey: Character = "n"
    func notSure(_ rule: String) -> String { "„\(rule)” nie jest pewna" }
    func spentThisMonth(_ dollars: String) -> String { "W tym miesiącu: \(dollars) USD" }
    func aiFailed(_ detail: String) -> String { "AI: \(detail)" }
    let agentEdited = "Agent zmienił treść. Przeczytaj przed wysłaniem."
    let agentTitle = "Agent (MCP)"
    let agentNote = "Agent na tym Macu czyta pocztę i pisze szkice. Nie może wysyłać."
    let serverLabel = "Serwer"
    let serverOn = "Działa"
    let serverOff = "Wyłączony"
    let serverPortBusy = "Port zajęty przez inny program"
    let copySetup = "Kopiuj komendę"
    let newToken = "Nowy token"
    let activityLabel = "Ostatnie działania"
    let remindMe = "Przypomnij, gdy brak odpowiedzi"
    let remindButton = "Przypomnij"
    let followUpsTitle = "Czekam"
    let looseEndsTitle = "Do załatwienia"
    let unreadState = "Nieprzeczytane"
    let markedState = "Zaznaczone"
    let pickSender = "Wyślij z"
    let pickAccount = "Zmień konto"
    let proposesReplies = "Pisz odpowiedzi z wyprzedzeniem"
    let proposesRepliesHint = "Na maile od ludzi, z którymi już pisałeś. Używa modelu do pisania. Nic nie wysyła."
    let replyReady = "Odpowiedź gotowa"
    let readReply = "Zobacz odpowiedź"
    let proposedNote = "Napisało AI. Przeczytaj przed wysłaniem."
    let unchangedProposal = "Tekst AI bez zmian. Wysłać?"
    let startEmpty = "Usuń tekst AI"
    let promised = "Obiecane"
    let brief = "Brief"
    let briefing = "Czytam maile…"
    let notesTitle = "Notatki"
    let renameLabel = "Zmień nazwę"
    let deleteLabel = "Usuń"
    let keepLabel = "Zostaw"
    let deleteLabelForGood = "Usuń na stałe"
    func renameTo(_ name: String) -> String { "Zmień na \(name)" }
    func labelTaken(_ name: String) -> String { "\(name) już istnieje" }
    func labelRenamed(_ name: String) -> String { "Nowa nazwa: \(name)" }
    func labelDeleted(_ name: String) -> String { "Usunięto: \(name)" }
    func rulesGoOff(_ count: Int) -> String { count == 1 ? "Wyłączy 1 regułę." : "Wyłączy reguły: \(count)." }
    func deleteLabelQuestion(_ name: String) -> String { "Usunąć \(name)?" }
    func deleteLabelNote(_ threads: Int) -> String { "Wątki: \(threads), też w Gmailu. Bez cofania." }
    let typeNewName = "Wpisz nową nazwę"
    func labelEditFailed(_ name: String, _ error: String) -> String { "Nie zmieniłem \(name): \(error)" }
    let tidyTitle = "Sprzątanie"
    let tidyKeeps = "Zostają: z gwiazdką, szkice, sprawy do załatwienia i te, na które czekasz. Nic nie jest usuwane."
    let olderThan = "Starsze niż"
    let tidyOnce = "Zabierz je z odebranych"
    let tidyByItself = "Archiwizuj automaty po"
    let tidyByItselfHint = "Newslettery, powiadomienia, paragony. Maile od ludzi zostają."
    let whoFills = "Kto zapycha skrzynkę"
    let always = "Zawsze"
    let alwaysHint = "Archiwizuj teraz i odtąd"
    let nothingToTidy = "Nie ma czego sprzątać"
    func days(_ count: Int) -> String { count == 7 ? "tydzień" : count == 30 ? "miesiąc" : count == 90 ? "3 miesiące" : "\(count) dni" }
    func archiveCount(_ count: String) -> String { "Archiwizuj \(count)" }
    func inboxHolds(_ shown: String, _ count: Int) -> String { "W odebranych: \(shown)" }
    func tidyRunning(_ done: String, _ total: String) -> String { "Archiwizuję: \(done) z \(total)" }
    let readsMail = "Czytaj nowe maile do listy spraw"
    let readsMailHint = "Wysyła każdy nowy mail poza newsletterami"
    let companies = "Firmy"
    let otherThreads = "Cała reszta"
    let noCompany = "W tym wątku nie ma firmy"
    let companyOfThread = "Wszystko z tą firmą"
    let pin = "Przypnij na górze"
    let unpin = "Odepnij"
    let hideCompany = "Ukryj w pasku"
    let peopleTitle = "Ludzie"
    let filesTitle = "Pliki"
    let noFiles = "Brak plików"
    func allFrom(_ company: String) -> String { "Wszystko z \(company)" }
    func companyHidden(_ company: String) -> String { "Ukryto: \(company)" }
    let nothingLoose = "Wszystko załatwione."
    let finish = "Załatwione"
    let dueSoon = "Termin blisko"
    let yourTurn = "Twój ruch"
    let noAnswer = "Bez odpowiedzi"
    let dueLater = "Później"
    let dueToday = "Termin dziś"
    let dueTomorrow = "Termin jutro"
    func dueOn(_ day: String) -> String { "Termin \(day)" }
    func overdue(_ day: String) -> String { "Po terminie od \(day)" }
    func staysOpen(_ due: String) -> String { "Nadal otwarte: \(due)" }
    func finished(_ count: Int) -> String { count == 1 ? "Załatwione" : "Załatwione: \(count)" }
    let noReplyYet = "Brak odpowiedzi"
    let stopWaiting = "Przestań czekać"
    let stoppedWaiting = "Już nie czekasz"
    let writeFollowUp = "Napisz przypomnienie"
    let waitLonger = "Czekaj dłużej"
    let waitingForAny = "Czekam na: adresatów"
    let nobodyToWaitFor = "Nie ma na kogo czekać"
    let typeDays = "Dni robocze lub 12.01 9:00"
    let followUpTemplate = "Cześć,\n\nwracam do mojej ostatniej wiadomości."
    let followUpWish = "Krótkie, uprzejme przypomnienie: nie ma odpowiedzi na moją ostatnią wiadomość."
    func workingDays(_ count: Int) -> String {
        count == 1 ? "1 dzień roboczy" : (2...4).contains(count % 10) && !(12...14).contains(count % 100)
            ? "\(count) dni robocze" : "\(count) dni roboczych"
    }
    func weeks(_ count: Int) -> String {
        count == 1 ? "1 tydzień" : (2...4).contains(count % 10) && !(12...14).contains(count % 100)
            ? "\(count) tygodnie" : "\(count) tygodni"
    }
    func remindAfter(_ delay: String) -> String { "Przypomnienie: \(delay)" }
    func waitingUntil(_ when: String) -> String { "Czekam do: \(when)" }
    func waitingFor(_ who: String) -> String { "Czekam na: \(who)" }
    func waitingOnlyFor(_ who: String) -> String { "Czekam na: \(who)" }
    let snooze = "Odłóż"
    let snoozeUntil = "Odłóż do"
    let sendLater = "Wyślij później"
    let laterToday = "Później dzisiaj"
    let tomorrow = "jutro"
    let thisWeekend = "W weekend"
    let nextWeek = "Za tydzień"
    let otherTime = "Inny termin…"
    let typeTime = "14:00 albo 12.01 9:00"
    let appMustRun = "Wyjdzie tylko, gdy aplikacja działa"
    let snoozedTitle = "Odłożone"
    let scheduledTitle = "Zaplanowane"
    let changeTime = "Zmień termin"
    let sendNow = "Wyślij teraz"
    let editScheduled = "Edytuj"
    let bringBack = "Przywróć"
    let sendMissed = "termin minął, gdy aplikacja nie działała"
    func snoozedUntil(_ when: String) -> String { "Odłożono do: \(when)" }
    func scheduledFor(_ when: String) -> String { "Wyśle się: \(when)" }
    func movedToInbox(_ count: Int) -> String { "Przywrócono" }
    let summarize = "Streść"
    let summarizing = "Streszczam…"
    let writeWithAI = "Napisz z AI"
    let undoRewrite = "Cofnij przeróbkę"
    let writingTitle = "Instrukcje pisania"
    let writingHint = "Idą z każdym szkicem od modelu: ton, język, jak się podpisujesz."
    let skillsTitle = "Skille"
    let skillsHint = "W „Napisz z AI” wpisz `/nazwa`. Na tekście, który już napisałeś, skill go przerabia. Z importowanego SKILL.md używany jest tylko tekst."
    let skillNew = "Nowy skill"
    let skillImport = "Importuj SKILL.md…"
    let skillNewName = "skill"
    let skillName = "Nazwa skilla"
    let skillInstructions = "Instrukcje"
    let wishHint = "Co ma być w środku?  / to skille"
    let proposeReply = "Zaproponuj odpowiedź"
    let write = "Napisz"
    let modelWriting = "Piszę…"
    let rulesModel = "Reguły"
    let writeModelTitle = "Szkice i streszczenia"
    let workerTitle = "Worker"
    let workerNote = "Odkłada i wysyła, gdy Mac jest wyłączony. Dostaje identyfikatory i terminy, nie treść."
    let workerAddressLabel = "Adres"
    let workerSecretLabel = "Sekret"
    let workerCheck = "Sprawdź"
    let workerUnchecked = "Nie sprawdzono"
    let workerReachable = "Odpowiada"
    let workerNoToken = "Worker nie ma tokenu do tego konta"
    let workerKeepsIt = "Worker tego nie oddał"
    let heldByWorker = "Wyśle worker"
    let workerSilentNote = "Worker nie potwierdził. Sprawdź Wysłane: mogło wyjść."
    let takeBackAnyway = "Zwróć do szkiców"
    let swipeRightLabel = "Przesunięcie w prawo"
    let swipeLeftLabel = "Przesunięcie w lewo"
    let trashAction = "Usuń"
    let trashTitle = "Kosz"
    let spamTitle = "Spam"
    let reportSpam = "Zgłoś spam"
    let restore = "Przywróć"
    let notSpam = "To nie spam"
    let starredTitle = "Z gwiazdką"
    let allMail = "Wszystkie"
    let star = "Dodaj gwiazdkę"
    let unstar = "Usuń gwiazdkę"
    let moreActions = "Więcej"
    func trashed(_ count: Int) -> String { count == 1 ? "Przeniesiono do kosza" : "Przeniesiono do kosza: \(count)" }
    func reportedSpam(_ count: Int) -> String { count == 1 ? "Zgłoszono jako spam" : "Zgłoszono jako spam: \(count)" }
    func restored(_ count: Int) -> String { count == 1 ? "Przywrócono" : "Przywrócono: \(count)" }
    func starred(_ count: Int) -> String { count == 1 ? "Dodano gwiazdkę" : "Dodano gwiazdkę: \(count)" }
    func unstarred(_ count: Int) -> String { count == 1 ? "Usunięto gwiazdkę" : "Usunięto gwiazdkę: \(count)" }
    let readToggle = "Przeczytane lub nie"
    let markRead = "Przeczytane"
    let markUnread = "Nieprzeczytane"
    let nothing = "Nic"
    func markedRead(_ count: Int) -> String { count == 1 ? "Oznaczono jako przeczytane" : "Oznaczono jako przeczytane: \(count)" }
    func markedUnread(_ count: Int) -> String { count == 1 ? "Oznaczono jako nieprzeczytane" : "Oznaczono jako nieprzeczytane: \(count)" }
    let senderIconsLabel = "Ikony firm"
    let senderIconsNote = "DuckDuckGo pozna domeny, z których dostajesz pocztę"
    let photosLabel = "Zdjęcia współpracowników"
    let photosNote = "Z katalogu Google Workspace"
    let photosAsking = "Czekam na przeglądarkę"
    let photosShown = "Włączone"
    let turnOn = "Włącz"
    let turnOff = "Wyłącz"
    func photoProblem(_ problem: PhotoProblem) -> String {
        switch problem {
        case .consumer: "Tylko dla kont Google Workspace"
        case .refused: "Nie przyznano dostępu"
        case .blocked: "Zablokowane przez administratora"
        case .apiDisabled: "People API jest wyłączone w projekcie Cloud"
        case .noDirectory: "Katalog nie jest udostępniony"
        case .wrongAccount: "Wybrano inne konto"
        case .expired: "Dostęp wygasł"
        case .unreachable: "Brak połączenia z Google"
        }
    }
    let rulesTitle = "Reguły"
    let splitsTitle = "Splity"
    let newSplit = "Nowy"
    let newRule = "Nowa"
    let expandBundle = "Rozwiń grupę"
    let bundleSender = "Grupuj tego nadawcę"
    let unbundleSender = "Nie grupuj tego nadawcy"
    let cannotBundle = "Grupować można tylko pocztę automatyczną"
    let bundleTitle = "Zgrupować?"
    let bundleYes = "Grupuj"
    let bundleHelp = "`Spacja` rozwija. `E` archiwizuje całość, `U` oznacza jako przeczytane."
    func bundled(_ name: String) -> String { "Grupuję: \(name)" }
    func unbundled(_ name: String) -> String { "Już nie grupuję: \(name)" }
    func bundleOffer(_ name: String) -> String { "Pokazuj pocztę od \(name) w jednym wierszu" }
    func bundleCount(_ count: Int) -> String { "Wątki: \(count)" }
    func bundleRow(_ name: String, _ count: Int, open: Bool) -> String {
        "\(name), grupa: \(count), \(open ? "rozwinięta" : "zwinięta")"
    }
    let habitTitle = "Zrobić z tego regułę?"
    func habitFolder(_ who: String, _ name: String) -> String { "Od teraz przenosić pocztę od \(who) do \(name)" }
    func habitLabel(_ who: String, _ name: String) -> String { "Od teraz etykieta \(name) dla poczty od \(who)" }
    func habitArchive(_ who: String) -> String { "Od teraz archiwizować pocztę od \(who)" }
    let habitCreate = "Utwórz"
    let habitLater = "Nie teraz"
    let habitNever = "Nigdy dla tego nadawcy"
    let habitCreated = "Utworzono regułę"
    let ruleFromThread = "Utwórz regułę z tego wątku"
    let nameLabel = "Nazwa"
    let symbolTitle = "Symbol"
    let onTop = "Na górze paska"
    let showWhen = "Pokazuj, gdy"
    let ifLabel = "Jeśli"
    let thenLabel = "To"
    let matchAll = "wszystkie"
    let matchAny = "dowolny"
    let addCondition = "Warunek"
    let addAction = "Akcja"
    let save = "Zapisz"
    let deleteSplit = "Usuń split"
    let deleteRule = "Usuń regułę"
    let moveUp = "Wyżej"
    let moveDown = "Niżej"
    let splitNote = "Split niczego nie przenosi."
    let rulesNote = "Reguły działają od góry."
    let restSplit = "Reszta"
    let newsletterSplit = "Newslettery"
    let notificationSplit = "Powiadomienia"
    let internalSplit = "Internal"
    let everyAccount = "Wszystkie konta"
    let tryRule = "Sprawdź"
    let whyTitle = "Dlaczego to tu jest"
    let openRule = "Otwórz regułę"
    let undoRule = "Cofnij regułę"
    let byYou = "ty"
    let inGmail = "na serwerze"
    let keptFolder = "zostawiła folder ustawiony ręcznie"
    let incompleteRule = "Uzupełnij nazwę, warunek i akcję"
    let emptyRules = "Nie ma jeszcze reguł"
    let ruleOff = "wyłączona"
    let untitled = "Bez nazwy"
    func conditionName(_ field: Condition.Field) -> String {
        switch field {
        case .from: "nadawca zawiera"
        case .fromAddress: "adres nadawcy to"
        case .fromDomain: "domena nadawcy to"
        case .to: "odbiorca zawiera"
        case .toMe: "do mnie"
        case .subject: "temat zawiera"
        case .body: "treść zawiera"
        case .attachment: "ma załącznik"
        case .list: "lista mailingowa"
        case .automated: "wysłane automatem"
        case .label: "etykieta"
        case .ai: "Pytanie do AI"
        case .internalOnly: "wszyscy z mojej firmy"
        }
    }
    func actionName(_ kind: RuleAction.Kind) -> String {
        switch kind {
        case .addLabel: "dodaj etykietę"
        case .moveToFolder: "przenieś do folderu"
        case .archive: "zarchiwizuj"
        case .markRead: "oznacz jako przeczytane"
        }
    }
    func trialResult(_ matches: Int, checked: Int, unknown: Int) -> String { "Pasuje \(matches) z \(checked) sprawdzonych" + (unknown > 0 ? ", niewiadome: \(unknown)" : "") }
    func applyToOld(_ count: Int) -> String { "Zastosuj do pasujących (\(count))" }
    func ruleApplied(_ count: Int) -> String { "Reguła zastosowana: \(count)" }
    func ruleLine(_ name: String) -> String { "reguła „\(name)”" }
    func changeAdded(_ names: String) -> String { "dodała \(names)" }
    func changeRemoved(_ names: String) -> String { "zabrała \(names)" }
    let leftInbox = "zarchiwizowane"
    let backInInbox = "z powrotem w inboxie"

    let filesPending = "Załączniki jeszcze się pobierają"
    let awaitedFiles = "Pobieram załączniki…"

    let bodyFailed = "Nie mogę pobrać treści. Sprawdź połączenie."
    let demoTitle = "Tryb demo"
    let demoText = "Uruchom bez --demo, żeby dodać konto."
    let oauthMissing = "Brak konfiguracji OAuth"
    func oauthUnreadable(_ path: String) -> String { "Nie da się odczytać \(path). Potrzebny plik klienta typu Desktop app." }
    let loginFailed = "Logowanie nieudane"
    let loginDone = "Możesz zamknąć tę kartę i wrócić do aplikacji."

    // IMAP sign-in.
    let imapOther = "Inne konto (IMAP)"
    let menuAddIMAP = "Dodaj konto IMAP…"
    let imapTitle = "Dodaj konto IMAP"
    let imapNote = "Poczta jest odbierana przez IMAP i wysyłana przez SMTP, zawsze z szyfrowaniem."
    let imapLabelsLocal = "Etykiety kont IMAP są tylko na tym Macu: serwer ich nie ma."
    let imapEmail = "Adres e-mail"
    let imapPassword = "Hasło"
    let imapUser = "Nazwa użytkownika"
    let imapIncoming = "Serwer IMAP"
    let imapOutgoing = "Serwer SMTP"
    let imapPort = "Port"
    let imapSecurity = "Szyfrowanie"
    let imapSMTPPassword = "Hasło SMTP"
    let imapIfDifferent = "tylko jeśli inne"
    let imapMicrosoft = "Konta Microsoft nie przyjmują tu hasła. Użyj logowania Exchange."
    let imapNotAddress = "To nie jest adres e-mail"
    let imapOtherKind = "Ten adres jest już dodany w inny sposób. Najpierw usuń tamto konto."
    let imapRefused = "Serwer odrzucił nazwę użytkownika lub hasło"
    let imapChecking = "Sprawdzanie…"
    let imapFoldersNote = "Serwer nie mówi, który folder jest który. Sprawdź je."
    let imapNoFolder = "Brak"
    let imapNewFolder = "Utwórz nowy"
    let imapSpam = "Spam"
    let imapTrash = "Kosz"
    let imapAdd = "Dodaj konto"
    func imapFailed(_ reason: String) -> String { "Nie udało się połączyć. \(reason)" }

    let menuAddAccount = "Dodaj konto…"
    let menuHide = "Ukryj"
    let menuQuit = "Zakończ"
    let menuEdit = "Edycja"
    let menuCut = "Wytnij"
    let menuCopy = "Kopiuj"
    let menuPaste = "Wklej"
    let menuSelectAll = "Zaznacz wszystko"
    let menuWindow = "Okno"
    let menuMinimize = "Zminimalizuj"
    let menuClose = "Zamknij"
    let menuFile = "Plik"
    let menuMessage = "Wiadomość"
    let menuView = "Widok"
    let menuGo = "Idź"
    let menuHelp = "Pomoc"
    let menuMainWindow = "Okno główne"
    let keyboardShortcuts = "Skróty klawiszowe"
    let snippetsTitle = "Wstawki"
    let snippetName = "Nazwa wstawki"
    let snippetBody = "Treść"
    let snippetNew = "Nowa wstawka"
    let snippetMyName = "Moje imię i nazwisko"
    let snippetHint = "Wpisz `;nazwa` lub `⌘K` w wiadomości. {first_name} {company} {domain} {my_name} {date} {field:…} {cursor}. Klawisze: `N` nowa, `J` `K` wybór, `↩` edycja, `⌫` usuń, `Z` przywróć."
    let saveSelection = "Zapisz zaznaczenie jako wstawkę"
    let editSnippets = "Edytuj wstawki"
    let snippetDeleted = "Usunięto wstawkę. Z przywraca."
    let nextBlank = "Następne pole"
    let noAttachment = "Brak załącznika. Wysłać?"
    func agentAdded(_ who: String) -> String { "Agent dodał adresata: \(who). Wysłać?" }
    func newToThread(_ who: String) -> String { "Nowa firma w wątku: \(who). Wysłać?" }
    func forwardOutside(_ who: String) -> String { "Przekazujesz do: \(who). Wysłać?" }
    func severalCompanies(_ who: String) -> String { "Różne firmy: \(who). Wysłać?" }
    let backToMessage = "Wróć do wiadomości"
    let sendAnyway = "Wyślij mimo to"
    let sendLaterAnyway = "Wybierz czas mimo to"
    func fillIn(_ names: String) -> String { "Uzupełnij: \(names)" }
    func saveSnippet(_ name: String) -> String { "Zapisz jako ;\(name)" }
    func replaceSnippet(_ name: String) -> String { "Zastąp ;\(name)" }
    func snippetSaved(_ name: String) -> String { "Zapisano ;\(name)" }
    let dockBadgeLabel = "Liczba nieprzeczytanych w Docku"

    let inviteNew = "Nowe zaproszenie"
    let inviteUpdated = "Zmienione"
    let inviteCancelled = "Odwołane"
    let inviteEvent = "Wydarzenie"
    let allDay = "cały dzień"
    let repeatsSomehow = "Powtarza się"
    let oneOccurrence = "Jeden termin z serii"
    let answerYes = "Tak"
    let answerMaybe = "Może"
    let answerNo = "Nie"
    let joinMeeting = "Dołącz"
    let answerInGmail = "Odpowiedz w Gmailu"
    let opensGoogleCalendar = "Odpowiedź otwiera Kalendarz Google."
    let showInviteMail = "Pokaż oryginał"
    let hideInviteMail = "Ukryj oryginał"
    func inviteProposed(_ name: String) -> String { "\(name) proponuje nowy termin" }
    func changedTime(_ old: String, _ new: String) -> String { "Termin: \(old) → \(new)" }
    func changedPlace(_ old: String, _ new: String) -> String {
        "Miejsce: \(old.isEmpty ? "brak" : old) → \(new.isEmpty ? "brak" : new)"
    }
    func changedTitle(_ old: String, _ new: String) -> String { "Tytuł: \(old) → \(new)" }
    func callLinkChanged(_ service: String) -> String { service.isEmpty ? "Nowy link do rozmowy" : "Nowy link \(service)" }
    func callLinkAdded(_ service: String) -> String { service.isEmpty ? "Dodano link do rozmowy" : "Dodano link \(service)" }
    func callLinkRemoved(_ service: String) -> String { service.isEmpty ? "Usunięto link do rozmowy" : "Usunięto link \(service)" }
    func guestsAdded(_ names: String) -> String { "Dodani: \(names)" }
    func guestsRemoved(_ names: String) -> String { "Usunięci: \(names)" }
    func inviteReply(_ name: String, status: String) -> String {
        switch status {
        case "ACCEPTED": "\(name): tak"
        case "DECLINED": "\(name): nie"
        case "TENTATIVE": "\(name): może"
        default: "\(name): odpowiedź"
        }
    }
    func yourAnswer(_ status: String) -> String {
        "Twoja odpowiedź: " + (status == "ACCEPTED" ? "tak" : status == "DECLINED" ? "nie" : "może")
    }
    func organizedBy(_ name: String) -> String { "Organizator: \(name)" }
    func guests(_ names: String, more: Int) -> String { "Goście: \(names)" + (more > 0 ? " i \(more) więcej" : "") }
    func repeats(_ rule: Recurrence) -> String {
        let n = rule.interval
        var result = switch rule.frequency {
        case .daily: n == 1 ? "Codziennie" : "Co \(n) dni"
        case .weekly: n == 1 ? "Co tydzień" : "Co " + polishPlural(n, "tydzień", "tygodnie", "tygodni")
        case .monthly: n == 1 ? "Co miesiąc" : "Co " + polishPlural(n, "miesiąc", "miesiące", "miesięcy")
        case .yearly: n == 1 ? "Co rok" : "Co " + polishPlural(n, "rok", "lata", "lat")
        }
        if !rule.weekdays.isEmpty { result += ": " + rule.weekdays.map(weekday).joined(separator: ", ") }
        if let count = rule.count { result += ", " + polishPlural(count, "raz", "razy", "razy") }
        if let until = rule.until { result += ", do " + fullDate(until.day!, until.month!, until.year!) }
        return result
    }

    func nothingIn(_ title: String) -> String { "Nic nie czeka w: \(title)" }
    func to(_ names: String) -> String { "do \(names)" }
    func cc(_ names: String) -> String { "DW \(names)" }
    func messages(_ count: Int) -> String { polishPlural(count, "wiadomość", "wiadomości", "wiadomości") }
    func earlierMessages(_ count: Int) -> String { polishPlural(count, "wcześniejsza wiadomość", "wcześniejsze wiadomości", "wcześniejszych wiadomości") }
    func accountsTogether(_ count: Int) -> String { count == 1 ? "1 konto" : polishPlural(count, "konto razem", "konta razem", "kont razem") }
    func account(_ name: String) -> String { "konto \(name)" }
    func accountNamed(_ name: String) -> String { "Konto \(name)" }
    func accountCommand(_ name: String) -> String { "Konto: \(name)" }
    func signedOut(_ name: String) -> String { "Wylogowane konto\n\(name)" }
    func signedOutTip(_ name: String) -> String { "\(name): wylogowane" }
    func moreRows(_ count: Int) -> String { "Jeszcze \(count)" }
    func collapse(_ name: String) -> String { "Zwiń \(name)" }
    func databaseError(_ error: String) -> String { "Błąd bazy: \(error)" }
    func syncing(_ count: Int) -> String { "Synchronizuję: \(count). Szukanie będzie pełne po zakończeniu." }
    func archived(_ count: Int) -> String { "Zarchiwizowano: \(count)" }
    func moved(to name: String, _ count: Int) -> String { "Przeniesiono do \(name): \(count)" }
    func added(_ name: String, _ count: Int) -> String { "Dodano \(name): \(count)" }
    func removed(_ name: String, _ count: Int) -> String { "Usunięto \(name): \(count)" }
    func openMailAs(_ mode: ReadingMode) -> String {
        switch mode {
        case .auto: "Otwieraj maile jako: Auto"
        case .html: "Otwieraj maile jako: HTML"
        case .text: "Otwieraj maile jako: Tekst"
        }
    }
    func goTo(_ title: String) -> String { "Przejdź do: \(title)" }
    func searchFor(_ query: String) -> String { "Szukaj w poczcie: \(query)" }
    func create(_ name: String) -> String { "Utwórz „\(name)”" }
    func selected(_ count: Int) -> String { "Zaznaczone: \(count)" }
    func inManyFolders(_ count: Int) -> String { "Ten wątek jest w \(count) folderach naraz. Wybierz jeden (V)." }
    func syncFailed(_ account: String, _ error: String) -> String { "\(account): brak synchronizacji (\(error))" }
    func labelFailed(_ name: String, _ error: String) -> String { "Nie utworzyłem etykiety \(name): \(error)" }
    func cannotRead(_ name: String) -> String { "Nie można odczytać \(name)" }
    func createFile(_ path: String) -> String { "Utwórz \(path) według README." }
    func dayMonth(_ day: Int, _ month: Int) -> String { "\(day) \(["sty", "lut", "mar", "kwi", "maj", "cze", "lip", "sie", "wrz", "paź", "lis", "gru"][month - 1])" }
    func fullDate(_ day: Int, _ month: Int, _ year: Int) -> String { String(format: "%d.%02d.%d", day, month, year) }
    func weekday(_ number: Int) -> String { ["niedz.", "pon.", "wt.", "śr.", "czw.", "pt.", "sob."][number - 1] }

    /// 1 / 2-4 except 12-14 / the rest.
    private func polishPlural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        if count == 1 { return "1 \(one)" }
        let isFew = (2...4).contains(count % 10) && !(12...14).contains(count % 100)
        return "\(count) \(isFew ? few : many)"
    }
}
