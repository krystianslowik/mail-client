import Foundation
import MailCore

/// The list offered under the caret while ";name" is typed.
public struct SnippetList: Equatable, Sendable {
    public var rows: [Snippet]
    public var selected = 0
    /// The ";name" it will replace.
    public var range: NSRange
}

/// A change the window makes in the text box itself, so that it can be undone there.
public struct BodyInsertion: Equatable, Sendable {
    public var serial: Int
    public var range: NSRange
    /// Nil when only the selection moves.
    public var text: String?
    public var selection: NSRange
}

extension MailModel {
    // MARK: In the composer

    private func length(_ text: String) -> Int { (text as NSString).length }

    /// The selection of the body, or the start of it when the body never had the caret.
    private func bodySelection(_ composer: Composer) -> NSRange {
        let end = length(composer.body)
        guard let selection = composer.selection, selection.location <= end else { return NSRange(location: 0, length: 0) }
        return NSRange(location: selection.location, length: min(selection.length, end - selection.location))
    }

    /// The caret or the selection of the body moved.
    public func bodySelected(_ range: NSRange) {
        composer?.selection = range
        if let list = composer?.snippetList, range != NSRange(location: list.range.upperBound, length: 0) {
            composer?.snippetList = nil
        }
    }

    /// The body was typed in: a ";name" before the caret is offered what it may stand for.
    public func bodyTyped(_ range: NSRange) {
        composer?.selection = range
        let list = composer.flatMap { snippetList($0.body, caret: range) }
        composer?.snippetList = list
    }

    private func snippetList(_ body: String, caret: NSRange) -> SnippetList? {
        guard !snippets.isEmpty, caret.length == 0, let end = Range(caret, in: body)?.lowerBound else { return nil }
        var start = end
        while start > body.startIndex, Snippet.isTriggerCharacter(body[body.index(before: start)]) {
            body.formIndex(before: &start)
        }
        guard start > body.startIndex, body[body.index(before: start)] == ";" else { return nil }
        let typed = body[start..<end].lowercased()
        body.formIndex(before: &start)
        // In the middle of a sentence a semicolon is punctuation.
        if start > body.startIndex {
            let before = body[body.index(before: start)]
            guard before.isWhitespace || before == "(" else { return nil }
        }
        let rows = snippets.filter { !$0.trigger.isEmpty && $0.trigger.hasPrefix(typed) }.prefix(6)
        guard !rows.isEmpty else { return nil }
        return SnippetList(rows: Array(rows), range: NSRange(start..<end, in: body))
    }

    public func moveSnippetList(_ step: Int) -> Bool {
        guard let list = composer?.snippetList else { return false }
        composer?.snippetList?.selected = (list.selected + step + list.rows.count) % list.rows.count
        return true
    }

    public func takeSnippet(_ row: Int? = nil) -> Bool {
        guard let list = composer?.snippetList else { return false }
        let row = row ?? list.selected
        guard list.rows.indices.contains(row) else { return false }
        insert(list.rows[row], replacing: list.range)
        return true
    }

    @discardableResult
    public func closeSnippetList() -> Bool {
        guard composer?.snippetList != nil else { return false }
        composer?.snippetList = nil
        return true
    }

    /// Fills the snippet in for the first recipient and puts it where the selection is. Body only:
    /// nothing from a header can reach a header.
    public func insert(_ snippet: Snippet, replacing range: NSRange? = nil) {
        guard let current = composer else { return }
        let day = Calendar.current.dateComponents([.day, .month, .year], from: now())
        let values = SnippetText.Values(recipient: Address.list(from: current.to).first,
                                        myName: myName.isEmpty ? systemName : myName,
                                        date: text.fullDate(day.day!, day.month!, day.year!))
        let filled = SnippetText.expand(snippet.body, values)
        let range = range ?? bodySelection(current)
        let body = (current.body as NSString).replacingCharacters(in: range, with: filled.text)
        let selection = NSRange(location: range.location + filled.selection.location, length: filled.selection.length)
        change(range, filled.text, select: selection)
        composer?.snippetList = nil
        edit(.body, body)
        onChange()
    }

    private func change(_ range: NSRange, _ text: String?, select selection: NSRange) {
        // Counted here: a message opened again must not repeat a number the window has already seen.
        insertionSerial += 1
        composer?.insertion = BodyInsertion(serial: insertionSerial, range: range, text: text, selection: selection)
        composer?.selection = selection
    }

    /// Tab: the next blank after the selection, around to the first. Nil when nothing is blank.
    public func nextBlank(backwards: Bool = false) -> NSRange? {
        guard let current = composer else { return nil }
        let blanks = SnippetText.unfinished(current.body), selection = bodySelection(current)
        let next = backwards ? blanks.last { $0.upperBound <= selection.location } ?? blanks.last
            : blanks.first { $0.location >= selection.upperBound } ?? blanks.first
        if let next { composer?.selection = next }
        return next
    }

    /// Says what is still blank and selects the first of it.
    func refuseBlanks() -> Bool {
        guard let current = composer, let first = SnippetText.unfinished(current.body).first else { return false }
        var names = SnippetText.blankNames(current.body)
        if names.isEmpty { names = [(current.body as NSString).substring(with: first)] }
        composer?.problem = text.fillIn(names.joined(separator: ", "))
        change(first, nil, select: first)
        return true
    }

    /// The selected text of the message, when there is some to save.
    var selectedBody: String? {
        guard let current = composer else { return nil }
        let range = bodySelection(current)
        guard range.length > 0 else { return nil }
        return (current.body as NSString).substring(with: range)
    }

    var snippetEntries: [(OverlayRow, () -> Void)] {
        var list: [(OverlayRow, () -> Void)] = []
        let query = Folding.fold(overlayQuery.trimmingCharacters(in: .whitespaces))
        func add(_ title: String, _ action: @escaping () -> Void) {
            if query.isEmpty || Folding.fold(title).contains(query) { list.append((OverlayRow(title: title), action)) }
        }
        if selectedBody != nil { add(text.saveSelection) { self.show(.snippetName) } }
        for snippet in snippets where !snippet.trigger.isEmpty && !snippet.body.isEmpty {
            let preview = snippet.body.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(60)
            add(";\(snippet.trigger)  ·  \(preview)") { self.insert(snippet) }
        }
        add(text.editSnippets) { self.showSettings(.snippets) }
        return list
    }

    var snippetNameEntries: [(OverlayRow, () -> Void)] {
        let name = Snippet.trigger(overlayQuery.trimmingCharacters(in: .whitespaces))
        guard !name.isEmpty, let selected = selectedBody else { return [] }
        let exists = snippets.contains { $0.trigger == name }
        return [(OverlayRow(title: exists ? text.replaceSnippet(name) : text.saveSnippet(name), shortcut: "↩"), {
            let body = SnippetText.template(selected)
            if let index = self.snippets.firstIndex(where: { $0.trigger == name }) { self.snippets[index].body = body }
            else { self.snippets.append(Snippet(name: name, body: body)) }
            self.saveSnippets()
            self.toast = Toast(text: self.text.snippetSaved(name), canUndo: false)
        })]
    }

    // MARK: The settings page

    public var editedSnippet: Snippet? {
        snippets.first { $0.id == snippetSelected } ?? snippets.first
    }

    func saveSnippets() {
        attempt { try store.saveSnippetBook(SnippetBook(snippets: snippets, myName: myName)) }
    }

    public func setMyName(_ name: String) {
        myName = name
        saveSnippets()
    }

    public func selectSnippet(_ id: String) {
        snippetSelected = id
        onChange()
    }

    public func moveSnippetSelection(_ step: Int) {
        guard let index = snippets.firstIndex(where: { $0.id == editedSnippet?.id }) else { return }
        selectSnippet(snippets[min(max(index + step, 0), snippets.count - 1)].id)
    }

    /// The window puts the caret in the name of the snippet.
    public func editSnippet() {
        guard editedSnippet != nil else { return }
        snippetEdits += 1
        onChange()
    }

    public func newSnippet() {
        let snippet = Snippet(name: "", body: "")
        snippets.append(snippet)
        snippetSelected = snippet.id
        saveSnippets()
        editSnippet()
    }

    /// Typed text is saved as it comes; the fields already show it, so nothing is repainted.
    public func updateSnippet(_ id: String, name: String? = nil, body: String? = nil) {
        guard let index = snippets.firstIndex(where: { $0.id == id }) else { return }
        if let name { snippets[index].name = name }
        if let body { snippets[index].body = body }
        saveSnippets()
    }

    public func deleteSnippet() {
        guard let edited = editedSnippet, let index = snippets.firstIndex(where: { $0.id == edited.id }) else { return }
        deletedSnippet = (index, snippets.remove(at: index))
        snippetSelected = snippets.isEmpty ? nil : snippets[min(index, snippets.count - 1)].id
        saveSnippets()
        toast = Toast(text: text.snippetDeleted, canUndo: false)
        onChange()
    }

    public func restoreSnippet() {
        guard let (index, snippet) = deletedSnippet else { return }
        deletedSnippet = nil
        snippets.insert(snippet, at: min(index, snippets.count))
        snippetSelected = snippet.id
        saveSnippets()
        toast = nil
        onChange()
    }

    /// Keys of the settings page while no field has the caret.
    func snippetKey(_ key: Key) -> Bool {
        switch key {
        case .character("j"), .down: moveSnippetSelection(1)
        case .character("k"), .up: moveSnippetSelection(-1)
        case .character("n"): newSnippet()
        case .enter: editSnippet()
        case .character("\u{7F}"), .character("#"): deleteSnippet()
        case .character("z"): restoreSnippet()
        default: return false
        }
        return true
    }
}
