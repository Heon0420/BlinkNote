import Foundation

struct FormatSpan: Codable, Equatable {
    let location: Int
    let length: Int
    let bold: Bool
    let underline: Bool
}

enum ChecklistMarker {
    static let open = "○"
    static let done = "◉"
    private static let legacy = try! NSRegularExpression(pattern: "(?m)^[☐☑](?= )")

    static func state(of prefix: String) -> Bool? {
        switch prefix {
        case open + " ", "☐ ": false
        case done + " ", "☑ ": true
        default: nil
        }
    }

    static func roundedText(_ text: String) -> String {
        let rounded = NSMutableString(string: text)
        let matches = legacy.matches(in: text, range: NSRange(location: 0, length: rounded.length))
        for match in matches {
            let marker = rounded.substring(with: match.range)
            rounded.replaceCharacters(in: match.range, with: marker == "☑" ? done : open)
        }
        return rounded as String
    }
}

struct Note: Codable, Identifiable {
    let id: UUID
    var text: String
    var formatting: [FormatSpan]?

    init(text: String = "") {
        id = UUID()
        self.text = text
    }

    var title: String {
        let content = text.drop(while: \.isWhitespace)
        var firstLine = content.prefix(while: { !$0.isNewline }).trimmingCharacters(in: .whitespaces)
        if ChecklistMarker.state(of: String(firstLine.prefix(2))) != nil { firstLine = String(firstLine.dropFirst(2)) }
        guard !firstLine.isEmpty else { return L10n.text("untitled") }
        let shortened = String(firstLine.prefix(72))
        return shortened == firstLine ? shortened : shortened + "…"
    }

    var exportName: String {
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: #"/:\"<>|?*"#))
        let sanitized = title.unicodeScalars.map { invalid.contains($0) ? "-" : String($0) }.joined()
        var stem = ""
        var length = 0
        for character in sanitized {
            let bytes = String(character).utf8.count
            guard length + bytes <= 160 else { break }
            stem.append(character)
            length += bytes
        }
        stem = stem.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        return (stem.isEmpty ? L10n.text("filename") : stem) + ".txt"
    }
}

struct Notebook: Codable {
    var notes: [Note]
    var selectedID: UUID

    // Older versions can still read the complete, flat list of notes.
    struct Group: Codable {
        let count: Int
        let selection: UUID
    }
    var groups: [Group]?

    init(notes: [Note], selectedID: UUID) {
        self.notes = notes
        self.selectedID = selectedID
    }

    static func snapshot(_ books: [Notebook]) -> Notebook {
        var result = Notebook(notes: books.flatMap(\.notes), selectedID: books[0].selectedID)
        if books.count > 1 {
            result.groups = books.map { Group(count: $0.notes.count, selection: $0.selectedID) }
        }
        return result
    }

    func splitWindows() -> [Notebook] {
        let fallback = [Notebook(notes: notes, selectedID: selectedID)]
        guard let groups else { return fallback }
        var remaining = notes[...]
        var books: [Notebook] = []
        for group in groups {
            guard group.count > 0, group.count <= remaining.count else { return fallback }
            let slice = remaining.prefix(group.count)
            guard slice.contains(where: { $0.id == group.selection }) else { return fallback }
            books.append(Notebook(notes: Array(slice), selectedID: group.selection))
            remaining = remaining.dropFirst(group.count)
        }
        return remaining.isEmpty ? books : fallback
    }

    init() {
        let note = Note()
        notes = [note]
        selectedID = note.id
    }

    var selectedIndex: Int { notes.firstIndex { $0.id == selectedID }! }
    var selectedNote: Note { notes[selectedIndex] }
}

struct NoteStore {
    let url: URL

    static var local: NoteStore {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return NoteStore(url: directory.appendingPathComponent("local.jottemp.scratchpad", isDirectory: true)
            .appendingPathComponent("Notes.json"))
    }

    func load() throws -> Notebook {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Notebook()
        }
        let notebook = try JSONDecoder().decode(Notebook.self, from: data)
        let ids = Set(notebook.notes.map(\.id))
        guard ids.count == notebook.notes.count, ids.contains(notebook.selectedID) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return notebook
    }

    func save(_ notebook: Notebook) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(notebook).write(to: url, options: .atomic)
    }
}
