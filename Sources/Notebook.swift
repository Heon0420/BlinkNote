import Foundation

struct FormatSpan: Codable, Equatable {
    let location: Int
    let length: Int
    let bold: Bool
    let underline: Bool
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
        if firstLine.hasPrefix("☐ ") || firstLine.hasPrefix("☑ ") { firstLine = String(firstLine.dropFirst(2)) }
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
