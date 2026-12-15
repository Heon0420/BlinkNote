import AppKit

@main
@MainActor
struct BehaviorTests {
    static let firstText = "첫 메모 📝\n한글과 English\n\"literal\" -- text\t123"
    static let secondText = "두 번째 제목\n저장 버튼을 누르지 않은 내용"

    static func check(_ condition: Bool, _ description: String) {
        guard condition else {
            print("FAIL: \(description)")
            exit(1)
        }
        print("PASS: \(description)")
    }

    static func edit(_ editor: ScratchTextView, text: String) {
        let undo = editor.undoManager!
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        editor.breakUndoCoalescing()
        undo.endUndoGrouping()
    }

    static func buttons(in view: NSView) -> [NSButton] {
        (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
    }

    static var sessions: [AppDelegate] = []
    static func makeApp(_ store: NoteStore) -> NoteController {
        let delegate = AppDelegate(store: store)
        sessions.append(delegate)
        delegate.active.buildMenu()
        delegate.controllers.forEach { $0.buildWindow() }
        return delegate.active
    }

    static func checkWindows(in directory: URL) throws {
        let store = NoteStore(url: directory.appendingPathComponent("multi/Notes.json"))
        let first = makeApp(store)
        let session = first.owner
        first.window.makeKeyAndOrderFront(nil)
        let shelf = first.tabShelf
        let plus = buttons(in: shelf).first { $0.identifier?.rawValue == "addTab" }!
        let initialX = plus.frame.minX
        check(initialX == shelf.subviews.compactMap { $0 as? NoteTab }.first!.frame.maxX + 5,
              "Add button starts beside the first tab")
        edit(first.textView, text: "A")
        plus.performClick(nil)
        check(plus.frame.minX > initialX, "Add button follows the last visible tab")
        edit(first.textView, text: "B 한글")
        let editor = first.textView!
        editor.setSelectedRange(NSRange(location: 0, length: 1))
        first.toggleBold(nil)
        let moved = first.notebook.selectedID
        let tab = shelf.subviews.compactMap { $0 as? NoteTab }.first { $0.noteID == moved }!
        let start = tab.convert(NSPoint(x: 32, y: 14), to: nil)
        let outside = NSPoint(x: -60, y: 150)
        let track = tab.titleButton.trackTabDrag!
        track(.began(start))
        track(.moved(outside))
        check(tab.alphaValue < 1 && session.controllers.count == 1, "Dragging outside previews without changing ownership")
        track(.moved(start))
        track(.ended(start))
        check(tab.alphaValue == 1 && session.controllers.count == 1, "Dragging back cancels detachment")
        track(.began(start))
        track(.moved(outside))
        track(.ended(outside))
        let second = session.active
        check(session.controllers.count == 2 && first.textView.string == "A" && second.textView === editor &&
              second.notebook.selectedID == moved && second.notebook.selectedNote.formatting?.first?.bold == true,
              "Dropping outside transfers the editor and formatting exactly once")
        edit(second.textView, text: "B edited")
        edit(first.textView, text: "A edited")
        let restored = AppDelegate(store: store)
        check(restored.controllers.map { $0.notebook.selectedNote.text } == ["A edited", "B edited"],
              "Independent edits reload into two notebooks")
        let dock = session.applicationDockMenu(NSApp)!.items.first!
        check(NSApp.sendAction(dock.action!, to: dock.target, from: dock) && session.controllers.count == 3 &&
              session.active.textView.string.isEmpty, "Dock action opens a new blank window")
        let third = session.active
        let newTab = NSApp.mainMenu!.items[1].submenu!.items.first { $0.keyEquivalent == "t" }!
        check(newTab.target === third, "New tab shortcut targets the active window")
        third.window.close()
        check(session.controllers.count == 2, "Closing a blank window leaves the other windows intact")
        second.window.close()
        check(session.controllers.count == 1 && first.notebook.notes.count == 2 &&
              first.notebook.notes[1].text == "B edited", "Closing a populated window returns its tabs safely")
        first.selectTab(at: 1)
        edit(first.textView, text: "returned")
        check(try store.load().selectedNote.text == "returned", "Returned editor continues autosaving")
        for _ in 0..<7 { first.newTab(nil) }
        check(!shelf.hiddenIDs.isEmpty && plus.frame.maxX == shelf.bounds.width - 10,
              "The add button stays pinned when tabs overflow")
        first.window.close()
    }

    static func checkReorderingAndFormatting(in directory: URL) throws {
        let store = NoteStore(url: directory.appendingPathComponent("ReorderFormat/Notes.json"))
        let app = makeApp(store)
        let first = app.notebook.selectedID
        edit(app.textView, text: "한글 🍎\nTask")
        let selection = NSRange(location: 0, length: ("한글 🍎" as NSString).length)
        app.textView.setSelectedRange(selection)
        let controls = buttons(in: app.window.contentView!)
        let bold = controls.first { $0.identifier?.rawValue == "bold" }!
        let underline = controls.first { $0.identifier?.rawValue == "underline" }!
        let checklist = controls.first { $0.identifier?.rawValue == "checklist" }!
        let boldFrame = bold.convert(bold.bounds, to: nil)
        check(boldFrame.maxY < app.tabShelf.convert(app.tabShelf.bounds, to: nil).minY &&
              boldFrame.minY > app.textView.convert(app.textView.visibleRect, to: nil).maxY,
              "The formatting controls sit between the tabs and the editor")
        bold.performClick(nil)
        underline.performClick(nil)
        check(bold.state == .on && underline.state == .on && app.window.firstResponder === app.textView,
              "Formatting buttons show the selected styles and return focus to the editor")
        let saved = try store.load().selectedNote
        check(saved.formatting == [FormatSpan(location: 0, length: selection.length, bold: true, underline: true)],
              "Bold and underline persist for a UTF-16 range with Korean and emoji")
        app.undoAction(nil)
        check(try store.load().selectedNote.formatting?.first?.underline == false, "Undo saves the reverted formatting")
        app.redoAction(nil)
        check(try store.load().selectedNote.formatting == saved.formatting, "Redo restores persisted formatting")
        let loaded = makeApp(store)
        check(loaded.textView.savedFormatting() == saved.formatting, "Opening the app restores the actual editor styles")

        let editor = app.textView!
        editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
        checklist.performClick(nil)
        check(editor.string == "○ 한글 🍎\n○ Task" && app.notebook.selectedNote.title == "한글 🍎",
              "Checklist covers selected lines and keeps the note title")
        check(app.notebook.selectedNote.formatting?.first?.location == 2, "Adding checklist markers retains inline formatting")
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.insertNewline(nil)
        check(editor.string.hasSuffix("\n○ "), "Return adds an unchecked checklist item")
        editor.insertNewline(nil)
        check(editor.string.hasSuffix("Task\n"), "Return on an empty checklist line ends the list")
        app.newTab(nil)
        let second = app.notebook.selectedID
        app.newTab(nil)
        let third = app.notebook.selectedID
        let tabs = app.tabShelf.subviews.compactMap { $0 as? NoteTab }
        let dragged = tabs.first { $0.noteID == third }!
        let target = tabs.first { $0.noteID == first }!
        let firstSlot = target.frame.origin
        let secondSlot = tabs.first { $0.noteID == second }!.frame.origin
        let start = app.tabShelf.convert(NSPoint(x: dragged.frame.minX + 35, y: dragged.frame.midY), to: nil)
        let destination = app.tabShelf.convert(NSPoint(x: firstSlot.x + 55, y: dragged.frame.midY), to: nil)
        func mouse(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                               windowNumber: app.window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        dragged.titleButton.mouseDown(with: mouse(.leftMouseDown, at: start))
        dragged.titleButton.mouseDragged(with: mouse(.leftMouseDragged, at: destination))
        check(dragged.isDragging && dragged.frame.minX == firstSlot.x + 20 && target.frame.origin == secondSlot,
              "The dragged tab follows the pointer and neighboring tabs move before release")
        check(app.notebook.notes.map(\.id) == [first, second, third], "Tab changes remain a preview during a drag")
        dragged.titleButton.mouseDragged(with: mouse(.leftMouseDragged, at: start))
        check(target.frame.origin == firstSlot, "Reversing a drag returns neighboring tabs to their previous slots")
        dragged.titleButton.mouseDragged(with: mouse(.leftMouseDragged, at: destination))
        dragged.titleButton.mouseUp(with: mouse(.leftMouseUp, at: destination))
        check(!dragged.isDragging && dragged.frame.origin == firstSlot &&
              app.notebook.notes.map(\.id) == [third, first, second] &&
              app.tabShelf.subviews.compactMap { ($0 as? NoteTab)?.noteID } == [third, first, second],
              "Releasing the tab commits the previewed slot and updates tab traversal order")
        app.moveTab(first, relativeTo: second, after: true)
        let reordered = try store.load()
        check(reordered.notes.map(\.id) == [third, second, first] && reordered.selectedID == third,
              "Tab insertion works in both directions, persists order, and keeps the active tab")
    }

    static func checkCloseUndo(in directory: URL) throws {
        let store = NoteStore(url: directory.appendingPathComponent("CloseUndo/Notes.json"))
        let app = makeApp(store)
        let first = app.notebook.selectedID
        edit(app.textView, text: "첫 번째")
        app.newTab(nil)
        let second = app.notebook.selectedID
        edit(app.textView, text: "두 번째")
        app.confirmationHandler = { true }
        app.closeTab(nil)
        let editMenu = NSApp.mainMenu!.items[2].submenu!
        let undo = editMenu.items.first { $0.keyEquivalent == "z" && $0.keyEquivalentModifierMask == .command }!
        check(NSApp.sendAction(undo.action!, to: undo.target, from: undo), "Command-Z menu action dispatches")
        check(app.notebook.notes.map(\.id) == [first, second] && app.textView.string == "두 번째",
              "Command-Z reopens a closed tab with its text and position")
        check(try store.load().selectedID == second, "Reopened tab is autosaved")
        app.redoAction(nil)
        check(app.notebook.notes.map(\.id) == [first], "Redo re-closes the reopened tab")
        app.closeTab(nil)
        app.undoAction(nil)
        app.undoAction(nil)
        check(app.notebook.notes.map(\.id) == [first, second], "Repeated undo restores both tabs and removes the temporary blank tab")

        app.closeTab(nil)
        edit(app.textView, text: "편집 내용")
        app.undoAction(nil)
        check(app.notebook.notes.map(\.id) == [first] && app.textView.string == "첫 번째",
              "An edit after closing a tab is undone before reopening the tab")
        app.reopenClosedTab(nil)
        check(app.notebook.selectedID == second, "The reopen shortcut is available after text changes")
    }

    static func checkNumberedLists(in directory: URL) throws {
        let store = NoteStore(url: directory.appendingPathComponent("NumberedLists/Notes.json"))
        let app = makeApp(store)
        let editor = app.textView!
        func returnAfter(_ text: String) {
            edit(editor, text: text)
            editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
            let undo = editor.noteUndoManager
            undo.beginUndoGrouping()
            editor.insertNewline(nil)
            editor.breakUndoCoalescing()
            undo.endUndoGrouping()
        }
        returnAfter("1.")
        check(editor.string == "1.\n2. ", "Return after a bare number starts the next list item")
        app.undoAction(nil)
        check(editor.string == "1.", "One undo removes the continuation")
        returnAfter("1. 첫 번째\n2. 두 번째 📝")
        check(try store.load().selectedNote.text == "1. 첫 번째\n2. 두 번째 📝\n3. ",
              "Numbered list continuation uses the previous number and is autosaved")
        editor.insertNewline(nil)
        check(editor.string == "1. 첫 번째\n2. 두 번째 📝\n", "Return on an empty numbered item ends the list")
        returnAfter("  9. Ninth")
        check(editor.string == "  9. Ninth\n  10. ", "Numbered lists preserve indentation and cross digit boundaries")
        returnAfter("1.2")
        check(editor.string == "1.2\n", "A decimal is not a list marker")
    }

    static func checkSearchDuplicateAndPin(in directory: URL) throws {
        let store = NoteStore(url: directory.appendingPathComponent("SearchDuplicatePin/Notes.json"))
        let app = makeApp(store)
        let original = app.notebook.selectedID
        let legacy = "할 일\n☐ Café 주문 📝\n☑ 완료"
        app.textView.load(Note(text: legacy))
        app.textView.didChangeText()
        check(app.textView.string == "할 일\n○ Café 주문 📝\n◉ 완료",
              "Legacy square checkboxes open as round controls without losing their state")
        app.textView.setSelectedRange(NSRange(location: 0, length: 3))
        app.toggleBold(nil)
        let saved = try store.load().selectedNote
        let hits = TabSearchMatch.find(" cafe ", in: [saved, Note(text: "다른 메모")])
        let match = hits.first
        check(hits.count == 1 && match?.id == original &&
              match?.range.map { (saved.text as NSString).substring(with: $0) } == "Café",
              "Tab search finds a body-only match and returns its UTF-16 range")
        let appMenu = NSApp.mainMenu!.items[2].submenu!
        let find = appMenu.items.first { $0.keyEquivalent == "f" && $0.keyEquivalentModifierMask == .command }
        check(app.textView.usesFindBar && find?.tag == NSTextFinder.Action.showFindInterface.rawValue,
              "Command-F is connected to the native find bar")
        app.newTab(nil)
        let originalTab = app.tabShelf.subviews.compactMap { $0 as? NoteTab }.first { $0.noteID == original }!
        originalTab.onDuplicate?()
        let duplicate = try store.load().selectedNote
        check(duplicate.id != original && duplicate.text == saved.text && duplicate.formatting == saved.formatting &&
              app.notebook.notes[1].id == duplicate.id, "Duplicating an inactive tab copies its checklist and styling to a new tab beside it")
        edit(app.textView, text: "사본만 변경")
        check(try store.load().notes.first?.text == saved.text, "Editing a duplicate does not change its source note")
        app.toggleAlwaysOnTop(nil)
        check(app.window.level == .floating, "Always on Top uses the floating window level")
        app.toggleAlwaysOnTop(nil)
        check(app.window.level == .normal, "Toggling Always on Top again restores the normal window level")
    }

    static func checkLanguages() {
        for (input, expected) in [("ko-KR", "ko"), ("zh-CN", "zh-Hans"), ("zh-TW", "zh-Hant"),
                                  ("zh-Hant-HK", "zh-Hant"), ("zh-Hans-HK", "zh-Hans"),
                                  ("ja-JP", "ja"), ("es-MX", "es"), ("fr-FR", "en")] {
            check(L10n.resolve(selected: nil, system: input) == expected, "System language \(input) resolves to \(expected)")
        }
        check(L10n.resolve(selected: "es", system: "ko-KR") == "es", "Explicit language selection overrides the system language")
        check(Set(L10n.options.map { L10n.text("reopen_tab", language: $0.code) }).count == 6,
              "Every shipped localization provides its own reopen label")
    }

    static func delayedMouseDown(on tab: NoteTab, window: NSWindow) {
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: window.windowNumber, context: nil,
                                      eventNumber: 0, clickCount: 1, pressure: 1)!
        tab.mouseDown(with: event)
    }

    static func checkDelayedClickAfterClose(in directory: URL) throws {
        let store = NoteStore(url: directory.appendingPathComponent("ClosingTabs/Notes.json"))
        let delegate = makeApp(store)
        edit(delegate.textView, text: "남아 있을 메모")
        let remainingID = delegate.notebook.selectedID
        delegate.newTab(nil)
        let closing = delegate.tabShelf.subviews.compactMap { $0 as? NoteTab }.first { $0.isSelected }!
        closing.closeButton.performClick(nil)
        delayedMouseDown(on: closing, window: delegate.window)
        closing.titleButton.performClick(nil)
        check(delegate.notebook.notes.map(\.id) == [remainingID] && delegate.textView.string == "남아 있을 메모",
              "A delayed mouse click on a closed tab leaves the surviving editor intact")
        check(try store.load().selectedID == remainingID, "A delayed click cannot persist an invalid selected tab")
    }

    static func checkOverflow(in directory: URL) throws {
        let store = NoteStore(url: directory.appendingPathComponent("TabShelf/Notes.json"))
        var notebook = Notebook()
        notebook.notes = (1...6).map { Note(text: "탭 \($0)\n본문 \($0)") }
        notebook.selectedID = notebook.notes.last!.id
        try store.save(notebook)
        let delegate = makeApp(store)
        let shelf = delegate.tabShelf
        let window = delegate.window!
        let content = window.contentView!
        window.setContentSize(NSSize(width: 440, height: 320))
        content.layoutSubtreeIfNeeded()
        let visible = shelf.subviews.compactMap { $0 as? NoteTab }
        let overflow = buttons(in: shelf).first { $0.identifier?.rawValue == "hiddenTabs" }!
        check(!overflow.isHidden && overflow.title == "+4" && visible.count == 2,
              "Narrow windows use an overflow stack with an accurate count")
        check(!shelf.subviews.contains { $0 is NSScrollView } && visible.allSatisfy { $0.frame.maxX < overflow.frame.minX },
              "Visible tabs stay in a single row with no horizontal scroll view")
        check(visible.contains { $0.isSelected && $0.titleButton.title == "탭 6" },
              "The selected tab stays visible when the window narrows")
        check(visible.allSatisfy { $0.closeButton.frame.maxX <= $0.bounds.maxX && $0.closeButton.frame.minX > $0.titleButton.frame.maxX },
              "Narrow tabs keep their title and close button within bounds")

        let list = shelf.makeOverflowController()!.view
        let hiddenTabs = buttons(in: list).filter { !$0.title.isEmpty }
        check(hiddenTabs.map(\.title) == ["탭 1", "탭 2", "탭 3", "탭 4"], "The popover contains the hidden tabs in notebook order")
        hiddenTabs[1].performClick(nil)
        check(delegate.textView.string == "탭 2\n본문 2" && !shelf.hiddenIDs.contains(notebook.notes[1].id),
              "Choosing a hidden tab opens its note and reveals the tab in the strip")
        let newList = shelf.makeOverflowController()!.view
        let hiddenClose = buttons(in: newList).first { $0.toolTip == "‘탭 6’ 탭 닫기" }!
        let closingHiddenRow = hiddenClose.superview as! NoteTab
        delegate.confirmationHandler = { true }
        hiddenClose.performClick(nil)
        delayedMouseDown(on: closingHiddenRow, window: window)
        check(delegate.textView.string == "탭 2\n본문 2", "A delayed click from an obsolete popover row is ignored")
        check(try store.load().notes.map(\.title) == ["탭 1", "탭 2", "탭 3", "탭 4", "탭 5"],
              "A hidden tab can be confirmed and closed without closing the active tab")
        window.setContentSize(NSSize(width: 840, height: 320))
        content.layoutSubtreeIfNeeded()
        check(overflow.isHidden && shelf.hiddenIDs.isEmpty && shelf.subviews.compactMap { $0 as? NoteTab }.count == 5,
              "Widening the app reveals all tabs and removes the stack button")
    }

    static func checkWindowRestore(_ window: NoteWindow) {
        let display = NSRect(x: -1440, y: 0, width: 1440, height: 960)
        let desktop = NSRect(x: -1440, y: 48, width: 1440, height: 888)
        let initial = NSRect(x: -1100, y: 240, width: 701, height: 503)
        var placement = WindowPlacement()
        placement.observe(initial, desktop: desktop, display: display)
        let snapped = desktop.insetBy(dx: 8, dy: 8)
        placement.observe(snapped, desktop: desktop, display: display)
        check(placement.zoomTarget(desktop: desktop) == initial, "Restore command remembers a custom window size and position after desktop tiling")
        let start = NSPoint(x: snapped.midX, y: snapped.maxY - 14)
        placement.beginDrag(frame: snapped, pointer: start)
        check(placement.restoreDuringDrag(frame: snapped, pointer: start, desktop: desktop) == nil,
              "A click without dragging does not restore the window")
        let dragged = snapped.offsetBy(dx: 60, dy: -70)
        let pointer = NSPoint(x: start.x + 60, y: start.y - 70)
        let restored = placement.restoreDuringDrag(frame: dragged, pointer: pointer, desktop: desktop)
        check(restored?.size == initial.size && restored?.midX == pointer.x && restored?.maxY == pointer.y + 14,
              "Dragging a filled window restores its size under the pointer")
        check(placement.restoreDuringDrag(frame: dragged, pointer: pointer, desktop: desktop) == nil,
              "The drag restores at most once")
        placement.beginDrag(frame: snapped, pointer: start)
        check(placement.restoreDuringDrag(frame: initial, pointer: pointer, desktop: desktop) == nil,
              "The fallback leaves the operating system's own restore alone")
        placement.observe(initial, desktop: desktop, display: display)
        let half = NSRect(x: desktop.minX, y: desktop.minY, width: desktop.width / 2, height: desktop.height)
        placement.observe(half, desktop: desktop, display: display)
        placement.beginDrag(frame: half, pointer: start)
        check(placement.restoreDuringDrag(frame: half.offsetBy(dx: 0, dy: -70), pointer: pointer, desktop: desktop) == nil,
              "Dragging a window that only fills half of the desktop keeps its size")

        if let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            let custom = NSRect(x: visible.minX + 24, y: visible.minY + 32, width: 613, height: 389)
            window.setFrame(custom, display: false)
            window.updatePlacement()
            let item = NSApp.windowsMenu!.items.first { $0.action == #selector(NSWindow.zoom(_:)) }!
            check(NSApp.sendAction(item.action!, to: window, from: item) && window.frame == visible,
                  "Window menu zoom action fills a real AppKit window")
            check(NSApp.sendAction(item.action!, to: window, from: item) && window.frame == custom,
                  "Repeating the Window menu action restores the real window rectangle")
            window.setFrame(visible.insetBy(dx: 8, dy: 8), display: true)
            window.zoom(nil)
            check(window.frame == custom, "A real window filled by an external frame change also restores its prior rectangle")
            window.setFrame(visible, display: true)
            let titleGrip = NSPoint(x: visible.midX, y: visible.maxY - 14)
            window.beginWindowDrag(at: titleGrip)
            window.setFrameOrigin(NSPoint(x: visible.minX, y: visible.minY - 75))
            window.updatePlacement(allowDragRestore: true, pointer: NSPoint(x: titleGrip.x, y: titleGrip.y - 75))
            check(window.frame.size == custom.size && window.frame.maxY == visible.maxY - 75,
                  "A real AppKit window follows the drag fallback and restores its custom size")
        }
    }

    static func main() throws {
        UserDefaults.standard.register(defaults: [L10n.preferenceKey: "ko"])
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let arguments = CommandLine.arguments
        if arguments.count == 3 {
            let directory = URL(fileURLWithPath: arguments[2])
            let store = NoteStore(url: directory.appendingPathComponent("Notes.json"))
            let delegate = makeApp(store)
            if arguments[1] == "--writer" {
                edit(delegate.textView, text: firstText)
                delegate.newTab(nil)
                edit(delegate.textView, text: secondText)
                guard delegate.storageError == nil else { exit(1) }
                // Wait for SIGKILL. Deliberately skip quit handlers and export.
                try Data().write(to: directory.appendingPathComponent("ready"))
                Thread.sleep(forTimeInterval: 15)
                exit(1)
            }
            check(delegate.notebook.notes.map(\.text) == [firstText, secondText], "SIGKILL followed by fresh process restores both unsaved-to-TXT tabs")
            check(delegate.notebook.selectedIndex == 1 && delegate.textView.string == secondText, "Reopen selects the last tab and restores its editor")
            check(buttons(in: delegate.window.contentView!).contains { $0.title == "두 번째 제목" && $0.state == .on }, "Restored selected tab displays the first line")
            return
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NoteStore(url: directory.appendingPathComponent("Notebook/Notes.json"))
        let delegate = makeApp(store)
        checkWindowRestore(delegate.window)
        check(delegate.storageError == nil && delegate.textView.string.isEmpty, "First launch starts with a blank tab")
        check(delegate.textView.isRichText && !delegate.textView.importsGraphics, "Formatting enabled without graphic attachments")
        edit(delegate.textView, text: firstText)
        check(try store.load().selectedNote.text == firstText, "Editing writes Unicode and newlines to disk before any quit callback")
        let firstButton = buttons(in: delegate.window.contentView!).first { $0.title == "첫 메모 📝" }
        check(firstButton != nil, "First-line title updates immediately in its tab button")
        check(Note(text: "\n  second line").title == "second line", "Leading blank lines do not hide the first written title")
        check(Note(text: " \n\t").title == "새 메모", "Blank note uses the default title")
        check(Note(text: "가/나:다\n별도 줄").exportName == "가-나-다.txt", "Proposed filename is safe and uses the first line")

        let firstID = delegate.notebook.selectedID
        delegate.newTab(nil)
        let secondID = delegate.notebook.selectedID
        check(firstID != secondID && delegate.textView.string.isEmpty, "New tab leaves the old one intact and supplies a blank editor")
        edit(delegate.textView, text: secondText)
        let export = directory.appendingPathComponent(delegate.notebook.selectedNote.exportName)
        try NoteController.writeText(delegate.notebook.selectedNote.text, to: export)
        check(try Data(contentsOf: export) == Data(secondText.utf8), "Export has exact UTF-8 text from only the current tab")
        try delegate.panel(self, validate: export)
        check((try? delegate.panel(self, validate: export.deletingPathExtension().appendingPathExtension("rtf"))) == nil,
              "Save panel validator rejects non-TXT names")
        let tabButton = buttons(in: delegate.window.contentView!).first { $0.title == "첫 메모 📝" }!
        tabButton.performClick(nil)
        check(delegate.notebook.selectedID == firstID && delegate.textView.string == firstText, "Tab button selects its own editor")
        check(try store.load().selectedID == firstID, "Tab selection is persisted")
        edit(delegate.textView, text: "바뀐 제목")
        delegate.selectTab(at: 1)
        check(delegate.textView.string == secondText, "Switching tabs preserves independent editor content")
        delegate.selectTab(at: 0)
        delegate.textView.undoManager?.undo()
        check(delegate.textView.string == firstText, "Undo is isolated to the tab where the edit occurred")
        check(try store.load().selectedNote.text == firstText, "Undo survives tab switching and is itself autosaved")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        delegate.copyContents(to: pasteboard)
        check(pasteboard.string(forType: .string) == firstText, "Copy all copies the current tab only")

        delegate.confirmationHandler = { false }
        delegate.closeTab(nil)
        check(delegate.notebook.notes.count == 2, "Cancelling tab close retains the note")
        delegate.confirmationHandler = { true }
        let undo = delegate.textView.undoManager!
        undo.beginUndoGrouping()
        delegate.clearNote(nil)
        undo.endUndoGrouping()
        check(try store.load().selectedNote.text.isEmpty, "Clearing persists the empty text")
        undo.undo()
        check(try store.load().selectedNote.text == firstText, "Clear can be undone and restored on disk")
        delegate.selectTab(at: 1)
        let activeEditor = delegate.textView!
        let firstTab = tabButton.superview as! NoteTab
        check(firstTab.closeButton.frame.minX > firstTab.titleButton.frame.maxX, "Each close button is at the right edge of its own tab")
        delegate.confirmationHandler = { false }
        firstTab.closeButton.performClick(nil)
        check(try store.load().notes.count == 2 && delegate.textView === activeEditor,
              "Cancelling an inactive tab's close preserves both tabs and active editor")
        delegate.confirmationHandler = { true }
        firstTab.closeButton.performClick(nil)
        check(try store.load().notes.map(\.id) == [secondID], "Inactive tab close button removes only its own note from disk")
        check(delegate.notebook.selectedID == secondID && delegate.textView === activeEditor && activeEditor.string == secondText,
              "Closing an inactive tab preserves the active note and editor instance")
        delegate.closeTab(nil)
        check(try store.load().notes.count == 1 && delegate.textView.string.isEmpty, "Closing the last tab leaves a blank editor")
        check(delegate.owner.applicationShouldTerminate(app) == .terminateNow, "Quit is permitted after successful saving")

        try Data("invalid JSON".utf8).write(to: store.url)
        let corrupt = makeApp(store)
        check(corrupt.storageError != nil, "Unreadable saved state reports an error")
        edit(corrupt.textView, text: "보존 테스트")
        check(try Data(contentsOf: store.url) == Data("invalid JSON".utf8), "Editing after a load error does not overwrite the existing file")

        try checkDelayedClickAfterClose(in: directory)
        try checkOverflow(in: directory)
        let windowMenu = NSApp.windowsMenu!
        let closeWindowItem = windowMenu.items.first { $0.action == #selector(NSWindow.performClose(_:)) }!
        check(closeWindowItem.keyEquivalent == "w" && closeWindowItem.keyEquivalentModifierMask == [.option, .command],
              "Option-Command-W is wired to close the window")
        let noteMenu = NSApp.mainMenu!.items[1].submenu!
        let closeTabItem = noteMenu.items.first { $0.action == #selector(NoteController.closeTab(_:)) }!
        check(closeTabItem.keyEquivalent == "w" && closeTabItem.keyEquivalentModifierMask == .command,
              "Command-W closes the active tab")
        let closingApp = makeApp(NoteStore(url: directory.appendingPathComponent("window-close.json")))
        edit(closingApp.textView, text: "Keep this note")
        let selected = closingApp.notebook.selectedID
        check(closingApp.windowShouldClose(closingApp.window), "Window close is allowed without terminating the app")
        check(closingApp.notebook.notes.count == 1 && closingApp.notebook.selectedID == selected,
              "Closing the window does not delete its active tab")
        try checkWindows(in: directory)
        try checkCloseUndo(in: directory)
        try checkReorderingAndFormatting(in: directory)
        try checkNumberedLists(in: directory)
        try checkSearchDuplicateAndPin(in: directory)
        checkLanguages()

        let menu = app.mainMenu!.items[1].submenu!
        check(menu.items.contains { $0.keyEquivalent == "s" && $0.action == #selector(NoteController.saveText(_:)) }, "Cmd+S is connected to the export action")
        check(menu.items.contains { $0.keyEquivalent == "t" && $0.action == #selector(NoteController.newTab(_:)) }, "Cmd+T is connected to the new-tab action")
    }
}
