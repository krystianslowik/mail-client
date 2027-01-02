import Foundation
import MailCore

/// One place for a client: the threads of a company in every folder, its people, files and what is open.
extension MailModel {
    private static let companiesShown = 6
    /// Silent for longer, a company leaves the sidebar. Its threads stay a key away.
    private static let companyAge: TimeInterval = 90 * 86_400
    static let companyGroup = "companies/"

    public var company: String? {
        if case .company(let domain) = mailbox, search == nil { domain } else { nil }
    }

    /// The page of the company is in the pane, and no thread.
    public var showsCompany: Bool { company != nil && cursor == nil && marked.isEmpty }

    func loadCompanies() throws {
        companies = try store.companies(accountID: scope, open: Array(ends.values), now: now(), since: now().addingTimeInterval(-Self.companyAge))
        companyChoice = try store.companyChoice()
        companyPage = try company.map { try store.companyPage($0, accountID: scope) }
    }

    /// What is open first, then everything, newest first.
    func listCompany(_ domain: String) throws {
        let all = try addressed(store.threads(.company(domain), accountID: scope, limit: limit))
        let open = all.filter { ends[$0.key].map { $0.kind != .draft } ?? false }
        let rest = all.filter { thread in !open.contains { $0.key == thread.key } }
        threads = open + rest
        guard let first = open.first, let next = rest.first else { return }
        headings = [first.key: text.looseEndsTitle, next.key: text.otherThreads]
    }

    public var companiesOpen: Bool { !isClosed(group: Self.companyGroup) }

    public var companyRows: [SidebarRow] {
        guard !companies.isEmpty else { return [] }
        let heading = SidebarRow(kind: .group, title: text.companies, groupKey: Self.companyGroup, open: companiesOpen)
        guard companiesOpen else { return [heading] }
        let shown = companies.enumerated().filter {
            $0.offset < max(Self.companiesShown, companyChoice.pinned.count) || showsAllCompanies || $0.element.domain == company
        }.map(\.element)
        var rows = shown.map {
            SidebarRow(kind: .company, title: Company.name($0.domain), target: .company($0.domain), count: $0.open,
                       selected: editor == nil && company == $0.domain)
        }
        let hidden = companies.count - shown.count
        if hidden > 0 { rows.append(SidebarRow(kind: .moreCompanies, title: text.moreRows(hidden))) }
        else if showsAllCompanies { rows.append(SidebarRow(kind: .moreCompanies, title: text.showLess)) }
        return [heading] + rows
    }

    func toggleMoreCompanies() {
        showsAllCompanies.toggle()
        onChange()
    }

    /// The company of the thread at hand; nil for a colleague or a private address.
    public var targetCompany: String? {
        guard marked.isEmpty, let cursor, !cursor.isBundle, company == nil else { return nil }
        return try? store.company(of: cursor)
    }

    public func openCompany() {
        guard let domain = targetCompany else {
            guard company == nil, cursor != nil else { return }
            toast = Toast(text: text.noCompany, canUndo: false)
            return onChange()
        }
        go(to: .company(domain))
    }

    public func write(to person: Address) {
        guard let account = scope ?? companyAccount ?? senderAccount else { return }
        var composer = Composer(Draft(accountID: account, to: [person], body: signature(account)), inline: false)
        composer.seed = composer.body
        open(composer: composer)
    }

    /// The account the company's newest thread is in: the one its people know.
    private var companyAccount: String? { threads.max { $0.date < $1.date }?.accountID }

    /// The brief, while no newer mail of the company has come.
    public var brief: Brief? {
        guard let company, let known = briefs[company], known.upTo == threads.map(\.date).max() else { return nil }
        return known
    }

    public var canBrief: Bool {
        company != nil && accounts.contains { (scope == nil || $0.id == scope) && canWrite($0.id) }
    }

    public func askBrief() {
        guard canBrief, brief == nil, let company, let latest = threads.map(\.date).max() else { return }
        briefs[company] = Brief(upTo: latest)
        onEffect(.brief(company: company, accountID: scope, language: language.name))
        onChange()
    }

    public func briefed(_ company: String, _ result: String?, problem: String? = nil) {
        if let result { briefs[company]?.text = result }
        else {
            briefs[company] = nil
            if let problem { toast = Toast(text: problem, canUndo: false) }
        }
        onChange()
    }

    /// Notes are read as the page opens and written as they are typed.
    public func companyNote(_ domain: String) -> String { (try? store.companyNote(domain)) ?? "" }
    public func setCompanyNote(_ domain: String, _ note: String) { attempt { try store.saveCompanyNote(domain, note) } }

    public func openFile(_ file: CompanyPage.File) {
        onEffect(.openAttachment(accountID: file.accountID, messageID: file.messageID, file.attachment, save: false))
    }

    func changeCompanies(_ change: (inout CompanyChoice) -> Void) {
        attempt {
            var choice = try store.companyChoice()
            change(&choice)
            try store.save(choice)
        }
        reload()
    }

    func hideCompany(_ domain: String) {
        changeCompanies {
            $0.hidden.insert(domain)
            $0.pinned.removeAll { $0 == domain }
        }
        toast = Toast(text: text.companyHidden(Company.name(domain)), canUndo: false)
        onChange()
    }
}

public struct Brief: Equatable, Sendable {
    /// The newest mail it covers.
    public var upTo: Date
    /// nil while it is being written.
    public var text: String?
}
