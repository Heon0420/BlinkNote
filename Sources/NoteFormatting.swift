import AppKit

final class ScratchTextView: NSTextView {
    let noteUndoManager = UndoManager()
    private static let regular = NSFont.monospacedSystemFont(ofSize: 15, weight: .regular)
    private static let bold = NSFont.monospacedSystemFont(ofSize: 15, weight: .bold)
    private static let numberedPrefix = try! NSRegularExpression(pattern: #"^([ \t]*)([0-9]+)\.(?:[ \t]+|$)"#)
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }

    func load(_ note: Note) {
        string = ChecklistMarker.roundedText(note.text)
        guard let storage = textStorage else { return }
        for span in note.formatting ?? [] {
            guard span.location >= 0, span.length > 0, span.location <= storage.length,
                  span.length <= storage.length - span.location else { continue }
            let range = NSRange(location: span.location, length: span.length)
            if span.bold { storage.addAttribute(.font, value: Self.bold, range: range) }
            if span.underline { storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
        }
    }

    func savedFormatting() -> [FormatSpan]? {
        guard let storage = textStorage else { return nil }
        var spans: [FormatSpan] = []
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attributes, range, _ in
            let bold = Self.isBold(attributes)
            let underline = Self.isUnderlined(attributes)
            if bold || underline {
                spans.append(FormatSpan(location: range.location, length: range.length, bold: bold, underline: underline))
            }
        }
        return spans.isEmpty ? nil : spans
    }

    private static func isBold(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
        (attributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true
    }

    private static func isUnderlined(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
        (attributes[.underlineStyle] as? Int ?? 0) != 0
    }

    private var currentStyle: [NSAttributedString.Key: Any] {
        let selection = selectedRange()
        guard selection.length > 0, let storage = textStorage, selection.location < storage.length else {
            return typingAttributes
        }
        return storage.attributes(at: selection.location, effectiveRange: nil)
    }

    var hasBoldStyle: Bool { Self.isBold(currentStyle) }
    var hasUnderlineStyle: Bool { Self.isUnderlined(currentStyle) }

    func toggleStyle(bold: Bool) {
        guard !hasMarkedText(), let storage = textStorage else { return }
        let selection = selectedRange()
        let key: NSAttributedString.Key = bold ? .font : .underlineStyle
        let value: Any = bold
            ? (hasBoldStyle ? Self.regular : Self.bold) as Any
            : (hasUnderlineStyle ? 0 : NSUnderlineStyle.single.rawValue) as Any
        if selection.length == 0 {
            breakUndoCoalescing()
            var attributes = typingAttributes
            attributes[key] = value
            typingAttributes = attributes
        } else {
            let changed = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: selection))
            changed.addAttribute(key, value: value, range: NSRange(location: 0, length: changed.length))
            applyEdit(in: selection, replacement: changed, selection: selection, action: L10n.text(bold ? "bold" : "underline"))
        }
    }

    func toggleChecklist() {
        guard !hasMarkedText(), let storage = textStorage else { return }
        let selection = selectedRange()
        let whole = storage.string as NSString
        let range = whole.lineRange(for: selection)
        let replacement = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        let text = replacement.string as NSString
        var starts = [0]
        var offset = 0
        while offset < text.length {
            let line = text.lineRange(for: NSRange(location: offset, length: 0))
            offset = NSMaxRange(line)
            if offset < text.length { starts.append(offset) }
        }
        func marked(_ start: Int) -> Bool {
            start + 2 <= text.length && ChecklistMarker.state(of: text.substring(with: NSRange(location: start, length: 2))) != nil
        }
        let remove = starts.allSatisfy(marked)
        for start in starts.reversed() {
            if remove {
                replacement.deleteCharacters(in: NSRange(location: start, length: 2))
            } else if !marked(start) {
                var attributes = start < replacement.length ? replacement.attributes(at: start, effectiveRange: nil) : typingAttributes
                attributes[.font] = Self.regular
                attributes.removeValue(forKey: .underlineStyle)
                replacement.insert(NSAttributedString(string: ChecklistMarker.open + " ", attributes: attributes), at: start)
            }
        }
        let newSelection: NSRange
        if selection.length == 0 {
            let delta = replacement.length - range.length
            newSelection = NSRange(location: max(range.location, min(range.location + replacement.length, selection.location + delta)), length: 0)
        } else {
            newSelection = NSRange(location: range.location, length: replacement.length)
        }
        applyEdit(in: range, replacement: replacement, selection: newSelection, action: L10n.text("checklist"))
    }

    override func insertNewline(_ sender: Any?) {
        let caret = selectedRange()
        let whole = string as NSString
        guard !hasMarkedText(), caret.length == 0 else { super.insertNewline(sender); return }
        let line = whole.lineRange(for: caret)
        let content = whole.substring(with: line).trimmingCharacters(in: .newlines)
        let text = content as NSString
        guard caret.location == line.location + text.length else {
            super.insertNewline(sender)
            return
        }
        let next: String
        let emptyItem: Bool
        let action: String
        if ChecklistMarker.state(of: String(content.prefix(2))) != nil {
            next = ChecklistMarker.open + " "
            emptyItem = content.dropFirst(2).allSatisfy(\.isWhitespace)
            action = L10n.text("checklist")
        } else if let prefix = Self.numberedPrefix.firstMatch(in: content, range: NSRange(location: 0, length: text.length)),
                  let number = Int(text.substring(with: prefix.range(at: 2))), number < Int.max {
            let indent = text.substring(with: prefix.range(at: 1))
            next = "\(indent)\(number + 1). "
            // A bare marker starts a list. A marker followed only by spaces ends it.
            let numberEnd = NSMaxRange(prefix.range(at: 2)) + 1
            emptyItem = NSMaxRange(prefix.range) == text.length && text.length > numberEnd
            action = L10n.text("numbered_list")
        } else {
            super.insertNewline(sender)
            return
        }
        let range = emptyItem ? NSRange(location: line.location, length: text.length) : caret
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.regular, .foregroundColor: NSColor.textColor]
        let replacement = NSAttributedString(string: emptyItem ? "" : "\n" + next, attributes: attributes)
        let selection = NSRange(location: range.location + replacement.length, length: 0)
        applyEdit(in: range, replacement: replacement, selection: selection, action: action)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1, !hasMarkedText(), let storage = textStorage, let window {
            let hit = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
            let screen = window.convertPoint(toScreen: event.locationInWindow)
            let text = storage.string as NSString
            for index in [hit, hit - 1] where index >= 0 && index < text.length {
                let range = NSRange(location: index, length: 1)
                guard index + 1 < text.length,
                      let checked = ChecklistMarker.state(of: text.substring(with: NSRange(location: index, length: 2))),
                      text.lineRange(for: range).location == index,
                      firstRect(forCharacterRange: range, actualRange: nil).contains(screen) else { continue }
                let replacement = NSAttributedString(string: checked ? ChecklistMarker.open : ChecklistMarker.done,
                                                     attributes: storage.attributes(at: index, effectiveRange: nil))
                applyEdit(in: range, replacement: replacement, selection: selectedRange(), action: L10n.text("checklist"))
                return
            }
        }
        super.mouseDown(with: event)
    }

    private func applyEdit(in range: NSRange, replacement: NSAttributedString, selection: NSRange, action: String) {
        guard let storage = textStorage, NSMaxRange(range) <= storage.length else { return }
        breakUndoCoalescing()
        let previous = storage.attributedSubstring(from: range)
        let previousSelection = selectedRange()
        let inverse = NSRange(location: range.location, length: replacement.length)
        let manager = noteUndoManager
        let group = manager.groupingLevel == 0 && !manager.isUndoing && !manager.isRedoing
        if group { manager.beginUndoGrouping() }
        manager.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated {
                editor.applyEdit(in: inverse, replacement: previous, selection: previousSelection, action: action)
            }
        }
        manager.setActionName(action)
        if group { manager.endUndoGrouping() }

        storage.replaceCharacters(in: range, with: replacement)
        setSelectedRange(selection)
        didChangeText()
    }
}
