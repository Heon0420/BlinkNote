import AppKit
#if !BLINKNOTE_TESTS
import Sparkle
#endif
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let store: NoteStore
    private var loadFailed = false
    private(set) var storageError: String?
    private(set) var controllers: [NoteController] = []
    private weak var current: NoteController?
    var active: NoteController { current ?? controllers[0] }

    init(store: NoteStore = .local) {
        self.store = store
        super.init()
        do {
            controllers = try store.load().splitWindows().map { NoteController(owner: self, notebook: $0) }
        } catch {
            loadFailed = true
            storageError = L10n.text("load_error")
            controllers = [NoteController(owner: self, notebook: Notebook())]
        }
    }

    #if !BLINKNOTE_TESTS
    fileprivate lazy var updaterController = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
    )

    @objc fileprivate func toggleAutomaticUpdates(_ sender: Any?) {
        let updater = updaterController.updater
        updater.automaticallyDownloadsUpdates = !updater.automaticallyDownloadsUpdates
    }
    #endif

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        #if !BLINKNOTE_TESTS
        if menuItem.action == #selector(toggleAutomaticUpdates(_:)) {
            let updater = updaterController.updater
            menuItem.state = updater.automaticallyDownloadsUpdates ? .on : .off
            return updater.automaticallyChecksForUpdates
        }
        #endif
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        controllers[0].buildMenu()
        for controller in controllers {
            controller.buildWindow()
            if let current { controller.cascade(from: current.window) }
            controller.present()
        }
        NSApp.activate(ignoringOtherApps: true)
        if let storageError { active.presentError(L10n.text("autosave_unavailable"), detail: storageError) }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: L10n.text("new_tab"), action: #selector(newWindow(_:)), keyEquivalent: "").target = self
        return menu
    }

    @objc func newWindow(_ sender: Any?) {
        open(Notebook(), editor: nil, at: nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    fileprivate func open(_ book: Notebook, editor: NSScrollView?, at point: NSPoint?) {
        let previous = active
        if !previous.window.isVisible && !previous.window.isMiniaturized { previous.present() }
        let controller = NoteController(owner: self, notebook: book)
        controllers.append(controller)
        controller.adopt(editor, id: book.selectedID)
        controller.buildWindow()
        if let point {
            controller.position(at: point)
        } else {
            controller.cascade(from: previous.window)
        }
        controller.present()
        persist()
    }

    fileprivate func focus(_ controller: NoteController) {
        current = controller
        for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
            for item in menu.items where item.target is NoteController {
                item.target = controller
            }
        }
    }

    fileprivate func closed(_ controller: NoteController) {
        guard controllers.count > 1 else { return }
        controllers.removeAll { $0 === controller }
        let destination = controllers.first { $0.window.isMainWindow } ?? controllers.last!
        focus(destination)
        destination.absorb(controller)
        persist()
    }

    fileprivate func persist() {
        guard !loadFailed else { return }
        do {
            try store.save(Notebook.snapshot(controllers.map(\.notebook)))
            storageError = nil
        } catch {
            storageError = L10n.text("write_error")
        }
        controllers.forEach { $0.updateStorageStatus() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for controller in controllers where controller.textView != nil { controller.finishEditing() }
        if storageError != nil { persist() }
        if let storageError, controllers.contains(where: { $0.notebook.notes.contains { !$0.text.isEmpty } }) {
            return active.confirmDiscard(L10n.text("unsaved"), detail: storageError,
                                         button: L10n.text("quit_anyway")) ? .terminateNow : .terminateCancel
        }
        return .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { active.present() }
        return false
    }

    func applicationShouldSaveApplicationState(_ app: NSApplication) -> Bool { false }
    func applicationShouldRestoreApplicationState(_ app: NSApplication) -> Bool { false }
}

@MainActor
final class NoteController: NSObject, NSWindowDelegate, NSTextViewDelegate, NSOpenSavePanelDelegate, NSMenuItemValidation {
    unowned let owner: AppDelegate
    private(set) var window: NoteWindow!
    private(set) var textView: ScratchTextView!
    private(set) var notebook: Notebook
    var storageError: String? { owner.storageError }
    private var editorHost: NSView!
    private var activeScrollView: NSScrollView?
    private var editors: [UUID: NSScrollView] = [:]
    private var boldButton: NSButton?
    private var underlineButton: NSButton?
    private var searchTabsButton: NSButton?
    private let tabSearchPopover = NSPopover()
    let tabShelf = TabShelf()
    private let statusLabel = NSTextField(labelWithString: L10n.text("autosave"))
    private let statusIcon = NSImageView()
    private let tabUndo = UndoManager()
    private var preferTabUndo = false
    var confirmationHandler: (() -> Bool)?

    init(owner: AppDelegate, notebook: Notebook) {
        self.owner = owner
        self.notebook = notebook
        super.init()
        tabUndo.groupsByEvent = false
        tabUndo.levelsOfUndo = 50
        NotificationCenter.default.addObserver(self, selector: #selector(undoDidChange(_:)),
                                               name: Notification.Name.NSUndoManagerDidUndoChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(undoDidChange(_:)),
                                               name: Notification.Name.NSUndoManagerDidRedoChange, object: nil)
    }

    fileprivate func present() {
        owner.focus(self)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
    }

    fileprivate func cascade(from previous: NSWindow) {
        let frame = previous.frame
        window.cascadeTopLeft(from: NSPoint(x: frame.minX + 24, y: frame.maxY - 24))
    }

    fileprivate func position(at point: NSPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? window.screen else { return }
        var target = window.frame
        target.origin = NSPoint(x: point.x - 84, y: point.y + 46 - target.height)
        target = WindowPlacement.fit(target, inside: screen.visibleFrame)
        window.setFrame(target, display: false)
        if NoteMotion.allowed, let view = window.contentView {
            view.wantsLayer = true
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.91
            grow.toValue = 1
            grow.duration = 0.18
            grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.layer?.add(grow, forKey: "expand")
            NoteMotion.switchEditor(view)
        }
    }

    fileprivate func adopt(_ scroll: NSScrollView?, id: UUID) {
        guard let scroll else { return }
        scroll.removeFromSuperview()
        (scroll.documentView as? ScratchTextView)?.delegate = self
        editors[id] = scroll
    }

    fileprivate func absorb(_ other: NoteController) {
        // Closing a window never discards its notes.
        for note in other.notebook.notes where !note.text.isEmpty || other.notebook.notes.count > 1 {
            notebook.notes.append(note)
            adopt(other.editors.removeValue(forKey: note.id), id: note.id)
        }
        tabShelf.update(notes: notebook.notes, selectedID: notebook.selectedID, animated: true)
    }

    private func detach(_ id: UUID, at point: NSPoint) {
        guard let index = notebook.notes.firstIndex(where: { $0.id == id }) else { return }
        finishEditing()
        let note = notebook.notes.remove(at: index)
        let editor = editors.removeValue(forKey: id)
        if notebook.notes.isEmpty { notebook.notes.append(Note()) }
        if notebook.selectedID == id {
            notebook.selectedID = notebook.notes[min(index, notebook.notes.count - 1)].id
            showCurrentTab(animated: true)
        } else {
            tabShelf.update(notes: notebook.notes, selectedID: notebook.selectedID, animated: true)
        }
        owner.open(Notebook(notes: [note], selectedID: id), editor: editor, at: point)
    }

    func buildWindow() {
        NSWindow.allowsAutomaticWindowTabbing = false
        window = NoteWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "BlinkNote"
        window.minSize = NSSize(width: 440, height: 280)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.center()
        window.updatePlacement()

        let content = NSView()
        window.contentView = content

        let tabBar = ChromeSurface(tint: 0.075)
        tabShelf.onSelect = { [weak self] in self?.selectTab(id: $0) }
        tabShelf.onClose = { [weak self] in self?.closeTab(id: $0) }
        tabShelf.onDuplicate = { [weak self] in self?.duplicateTab(id: $0) }
        tabShelf.onMove = { [weak self] id, anchor, after in
            self?.moveTab(id, relativeTo: anchor, after: after)
        }
        tabBar.addSubview(tabShelf)

        let addTab = tabControl("plus", label: L10n.text("new_tab"), action: #selector(newTab(_:)))
        tabShelf.onDetach = { [weak self] id, point in self?.detach(id, at: point) }
        let searchTabs = tabControl("magnifyingglass", label: L10n.text("find_in_tabs"), action: #selector(findInTabs(_:)))
        searchTabs.toolTip = "\(L10n.text("find_in_tabs")) (⇧⌘F)"
        searchTabsButton = searchTabs
        tabShelf.installControls(add: addTab, search: searchTabs)
        let topDivider = ChromeRule()
        let formatBar = makeFormatBar()
        let formatDivider = ChromeRule()
        editorHost = NSView()
        editorHost.translatesAutoresizingMaskIntoConstraints = false

        let footer = ChromeSurface(tint: 0.035)
        statusIcon.translatesAutoresizingMaskIntoConstraints = false
        statusIcon.setAccessibilityElement(false)
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        updateStorageStatus()

        let copyButton = footerButton(L10n.text("copy_all"), icon: "doc.on.doc", action: #selector(copyAll(_:)),
                                      help: L10n.text("copy_help"))
        let clearButton = footerButton(L10n.text("clear"), icon: "eraser", action: #selector(clearNote(_:)),
                                       help: L10n.text("clear_help"))
        let saveButton = footerButton(L10n.text("save_button"), icon: "square.and.arrow.down", action: #selector(saveText(_:)),
                                      help: L10n.text("save_help"))
        let divider = ChromeRule()

        content.addSubview(tabBar)
        content.addSubview(topDivider)
        content.addSubview(formatBar)
        content.addSubview(formatDivider)
        content.addSubview(editorHost)
        content.addSubview(footer)
        content.addSubview(divider)
        footer.addSubview(statusIcon)
        footer.addSubview(statusLabel)
        footer.addSubview(saveButton)
        footer.addSubview(copyButton)
        footer.addSubview(clearButton)

        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: content.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: 40),
            tabShelf.topAnchor.constraint(equalTo: tabBar.topAnchor),
            tabShelf.bottomAnchor.constraint(equalTo: tabBar.bottomAnchor),
            tabShelf.leadingAnchor.constraint(equalTo: tabBar.leadingAnchor),
            tabShelf.trailingAnchor.constraint(equalTo: tabBar.trailingAnchor),
            topDivider.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            topDivider.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            formatBar.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            formatBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            formatBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            formatBar.heightAnchor.constraint(equalToConstant: 30),
            formatDivider.topAnchor.constraint(equalTo: formatBar.bottomAnchor),
            formatDivider.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            formatDivider.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            editorHost.topAnchor.constraint(equalTo: formatDivider.bottomAnchor),
            editorHost.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            editorHost.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            editorHost.bottomAnchor.constraint(equalTo: divider.topAnchor),
            divider.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 52),
            statusIcon.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 16),
            statusIcon.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            statusIcon.widthAnchor.constraint(equalToConstant: 14),
            statusIcon.heightAnchor.constraint(equalToConstant: 14),
            statusLabel.leadingAnchor.constraint(equalTo: statusIcon.trailingAnchor, constant: 6),
            statusLabel.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -14),
            clearButton.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            copyButton.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -8),
            copyButton.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            saveButton.trailingAnchor.constraint(equalTo: copyButton.leadingAnchor, constant: -8),
            saveButton.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            saveButton.leadingAnchor.constraint(greaterThanOrEqualTo: statusLabel.trailingAnchor, constant: 12)
        ])
        content.layoutSubtreeIfNeeded()
        showCurrentTab()
    }

    private func tabControl(_ symbol: String, label: String, action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    private func footerButton(_ title: String, icon: String, action: Selector, help: String) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        button.imagePosition = .imageLeading
        button.toolTip = help
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    private func makeFormatBar() -> ChromeSurface {
        let bold = formatButton("bold", symbol: "bold", shortcut: "⌘B", action: #selector(toggleBold(_:)))
        let underline = formatButton("underline", symbol: "underline", shortcut: "⌘U", action: #selector(toggleUnderline(_:)))
        let checklist = formatButton("checklist", symbol: "checklist", shortcut: "⇧⌘L", action: #selector(toggleChecklist(_:)))
        bold.setButtonType(.pushOnPushOff)
        underline.setButtonType(.pushOnPushOff)
        boldButton = bold
        underlineButton = underline

        let bar = ChromeSurface(tint: 0.025)
        let buttons = NSStackView(views: [bold, underline, checklist])
        buttons.orientation = .horizontal
        buttons.spacing = 6
        buttons.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(buttons)
        NSLayoutConstraint.activate([
            buttons.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 16),
            buttons.centerYAnchor.constraint(equalTo: bar.centerYAnchor)
        ])
        return bar
    }

    private func formatButton(_ key: String, symbol: String, shortcut: String, action: Selector) -> NSButton {
        let title = L10n.text(key)
        let button = footerButton(title, icon: symbol, action: action, help: "\(title) (\(shortcut))")
        button.controlSize = .small
        button.identifier = NSUserInterfaceItemIdentifier(key)
        return button
    }

    private func updateFormatButtons() {
        guard let textView else { return }
        boldButton?.state = textView.hasBoldStyle ? .on : .off
        underlineButton?.state = textView.hasUnderlineStyle ? .on : .off
    }

    private func makeEditor(for note: Note) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let textView = ScratchTextView(frame: NSRect(x: 0, y: 0, width: 680, height: 430))
        textView.isRichText = true
        textView.usesFontPanel = false
        textView.importsGraphics = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        if #available(macOS 15.0, *) {
            textView.writingToolsBehavior = .none
        }
        textView.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 22, height: 20)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.containerSize = NSSize(width: 640, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel(L10n.text("editor_label"))
        textView.load(note)
        textView.delegate = self
        scrollView.documentView = textView
        return scrollView
    }

    private func showCurrentTab(animated: Bool = false) {
        let note = notebook.selectedNote
        window.title = note.text.isEmpty ? "BlinkNote" : note.title + " — BlinkNote"
        let scrollView = editors[note.id] ?? makeEditor(for: note)
        editors[note.id] = scrollView
        activeScrollView?.removeFromSuperview()
        activeScrollView = scrollView
        editorHost.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: editorHost.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: editorHost.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: editorHost.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: editorHost.trailingAnchor)
        ])
        textView = scrollView.documentView as? ScratchTextView
        window.makeFirstResponder(textView)
        updateFormatButtons()
        tabShelf.update(notes: notebook.notes, selectedID: notebook.selectedID, animated: animated)
        if animated { NoteMotion.switchEditor(scrollView) }
    }

    func moveTab(_ id: UUID, relativeTo anchor: UUID, after: Bool) {
        guard id != anchor, let from = notebook.notes.firstIndex(where: { $0.id == id }),
              let target = notebook.notes.firstIndex(where: { $0.id == anchor }) else { return }
        let insertion = target + (after ? 1 : 0) - (from < target ? 1 : 0)
        guard from != insertion else { return }
        let moved = notebook.notes.remove(at: from)
        notebook.notes.insert(moved, at: insertion)
        tabShelf.update(notes: notebook.notes, selectedID: notebook.selectedID, animated: true)
        persist()
    }

    func selectTab(at index: Int) {
        guard notebook.notes.indices.contains(index) else { return }
        selectTab(id: notebook.notes[index].id)
    }

    private func selectTab(id: UUID) {
        // A click can arrive from a tab that the notebook has already removed.
        guard notebook.notes.contains(where: { $0.id == id }) else { return }
        if id == notebook.selectedID {
            tabShelf.update(notes: notebook.notes, selectedID: notebook.selectedID, animated: false)
            window.makeFirstResponder(textView)
            return
        }
        finishEditing()
        notebook.selectedID = id
        showCurrentTab(animated: true)
        persist()
    }

    @objc func newTab(_ sender: Any?) {
        finishEditing()
        insertTab(Note(), at: notebook.notes.endIndex)
    }

    @objc private func duplicateActiveTab(_ sender: Any?) {
        duplicateTab(id: notebook.selectedID)
    }

    func duplicateTab(id: UUID) {
        guard let index = notebook.notes.firstIndex(where: { $0.id == id }) else { return }
        finishEditing()
        let source = notebook.notes[index]
        var duplicate = Note(text: source.text)
        duplicate.formatting = source.formatting
        insertTab(duplicate, at: index + 1)
    }

    private func insertTab(_ note: Note, at index: Int) {
        notebook.notes.insert(note, at: index)
        notebook.selectedID = note.id
        showCurrentTab(animated: true)
        persist()
    }

    @objc func closeTab(_ sender: Any?) {
        closeTab(id: notebook.selectedID)
    }

    private func closeTab(id: UUID) {
        guard notebook.notes.contains(where: { $0.id == id }) else { return }
        finishEditing()
        guard let note = notebook.notes.first(where: { $0.id == id }) else { return }
        if !note.text.isEmpty {
            guard confirmDiscard(L10n.format("close_title", note.title),
                                 detail: L10n.text("close_detail"),
                                 button: L10n.text("close_tab")) else {
                window.makeFirstResponder(textView)
                return
            }
        }
        removeTab(id: id)
    }

    private func removeTab(id: UUID) {
        // Resolve the index again after the modal confirmation.
        guard let index = notebook.notes.firstIndex(where: { $0.id == id }) else { return }
        let wasSelected = id == notebook.selectedID
        let note = notebook.notes.remove(at: index)
        let placeholder = notebook.notes.isEmpty ? Note() : nil
        if let placeholder { notebook.notes.append(placeholder) }
        if wasSelected { notebook.selectedID = notebook.notes[min(index, notebook.notes.count - 1)].id }
        if wasSelected {
            showCurrentTab(animated: true)
        } else {
            tabShelf.update(notes: notebook.notes, selectedID: notebook.selectedID, animated: true)
            window.makeFirstResponder(textView)
        }
        editors.removeValue(forKey: id)
        registerTabUndo { delegate in
            delegate.restoreTab(note, index: index, placeholderID: placeholder?.id)
        }
        preferTabUndo = true
        persist()
    }

    private func restoreTab(_ note: Note, index: Int, placeholderID: UUID?) {
        guard !notebook.notes.contains(where: { $0.id == note.id }) else { return }
        finishEditing()
        if let placeholderID,
           let blankIndex = notebook.notes.firstIndex(where: { $0.id == placeholderID && $0.text.isEmpty }) {
            notebook.notes.remove(at: blankIndex)
            editors.removeValue(forKey: placeholderID)
        }
        notebook.notes.insert(note, at: min(index, notebook.notes.count))
        notebook.selectedID = note.id
        showCurrentTab(animated: true)
        registerTabUndo { $0.removeTab(id: note.id) }
        preferTabUndo = true
        persist()
    }

    private func registerTabUndo(_ action: @escaping @MainActor (NoteController) -> Void) {
        let newGroup = !tabUndo.isUndoing && !tabUndo.isRedoing
        if newGroup { tabUndo.beginUndoGrouping() }
        tabUndo.registerUndo(withTarget: self) { delegate in
            MainActor.assumeIsolated { action(delegate) }
        }
        tabUndo.setActionName(L10n.text("close_tab"))
        if newGroup { tabUndo.endUndoGrouping() }
    }

    @objc func undoAction(_ sender: Any?) {
        finishEditing()
        if tabUndo.canUndo, preferTabUndo || textView.undoManager?.canUndo != true {
            tabUndo.undo()
        } else {
            textView.undoManager?.undo()
        }
    }

    @objc func redoAction(_ sender: Any?) {
        finishEditing()
        if preferTabUndo, tabUndo.canRedo {
            tabUndo.redo()
        } else {
            textView.undoManager?.redo()
        }
    }

    @objc func reopenClosedTab(_ sender: Any?) {
        if tabUndo.canUndo { tabUndo.undo() }
    }

    @objc private func showHiddenTabs(_ sender: Any?) { tabShelf.toggleOverflow(sender) }

    @objc private func findInTabs(_ sender: Any?) {
        guard let button = searchTabsButton, window.isVisible, window.attachedSheet == nil else { return }
        if tabSearchPopover.isShown {
            tabSearchPopover.close()
            return
        }
        finishEditing()
        let search = TabSearchController(notes: notebook.notes)
        search.onChoose = { [weak self] match in
            guard let self else { return }
            tabSearchPopover.close()
            selectTab(id: match.id)
            if let range = match.range, NSMaxRange(range) <= textView.string.utf16.count {
                textView.setSelectedRange(range)
                textView.scrollRangeToVisible(range)
                textView.showFindIndicator(for: range)
            }
        }
        search.onCancel = { [weak self] in self?.tabSearchPopover.close() }
        tabSearchPopover.behavior = .transient
        tabSearchPopover.animates = NoteMotion.allowed
        tabSearchPopover.contentViewController = search
        tabSearchPopover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        search.focusSearchField()
    }

    @objc func toggleAlwaysOnTop(_ sender: Any?) {
        guard let window else { return }
        window.level = window.level == .floating ? .normal : .floating
    }

    @objc private func nextTab(_ sender: Any?) {
        selectTab(at: (notebook.selectedIndex + 1) % notebook.notes.count)
    }

    @objc private func previousTab(_ sender: Any?) {
        selectTab(at: (notebook.selectedIndex + notebook.notes.count - 1) % notebook.notes.count)
    }

    func textDidChange(_ notification: Notification) {
        guard let editor = notification.object as? ScratchTextView, editor === textView else { return }
        updateCurrentText(editor.string)
        updateFormatButtons()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if (notification.object as? ScratchTextView) === textView { updateFormatButtons() }
    }

    func textViewDidChangeTypingAttributes(_ notification: Notification) {
        if (notification.object as? ScratchTextView) === textView { updateFormatButtons() }
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        (view as? ScratchTextView)?.noteUndoManager
    }

    @objc private func undoDidChange(_ notification: Notification) {
        guard let editor = textView, (notification.object as? UndoManager) === editor.noteUndoManager else { return }
        updateCurrentText(editor.string)
        updateFormatButtons()
    }

    fileprivate func finishEditing() {
        textView.unmarkText()
        textView.breakUndoCoalescing()
        updateCurrentText(textView.string)
    }

    private func updateCurrentText(_ text: String) {
        let index = notebook.selectedIndex
        let formatting = textView.savedFormatting()
        let changed = !notebook.notes[index].text.utf8.elementsEqual(text.utf8)
        guard changed || notebook.notes[index].formatting != formatting else { return }
        preferTabUndo = false
        notebook.notes[index].text = text
        notebook.notes[index].formatting = formatting
        if changed {
            tabShelf.updateTitle(for: notebook.notes[index])
            let title = text.isEmpty ? "BlinkNote" : notebook.notes[index].title + " — BlinkNote"
            if window.title != title { window.title = title }
        }
        persist()
    }

    private func persist() { owner.persist() }

    fileprivate func updateStorageStatus() {
        let icon = storageError == nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
        statusIcon.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        statusIcon.contentTintColor = storageError == nil ? .systemGreen : .systemRed
        statusLabel.stringValue = storageError == nil ? L10n.text("saved_locally") : L10n.text("autosave_error")
        statusLabel.textColor = storageError == nil ? .secondaryLabelColor : .systemRed
        statusLabel.toolTip = storageError
    }

    @objc func saveText(_ sender: Any?) {
        finishEditing()
        let note = notebook.selectedNote
        let panel = NSSavePanel()
        panel.title = L10n.text("save_as")
        panel.prompt = L10n.text("save")
        panel.allowedContentTypes = [.plainText]
        panel.allowsOtherFileTypes = false
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        panel.delegate = self
        panel.nameFieldStringValue = note.exportName
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Self.writeText(note.text, to: url)
            } catch {
                self?.presentError(L10n.text("export_error"), detail: error.localizedDescription)
            }
        }
    }

    func panel(_ sender: Any, validate url: URL) throws {
        guard url.pathExtension.lowercased() == "txt" else {
            throw NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteInvalidFileName.rawValue,
                          userInfo: [NSLocalizedDescriptionKey: L10n.text("extension_error")])
        }
    }

    static func writeText(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    fileprivate func presentError(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: L10n.text("ok"))
        alert.beginSheetModal(for: window, completionHandler: nil)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleAlwaysOnTop(_:)):
            menuItem.state = window?.level == .floating ? .on : .off
            return window != nil
        case #selector(showHiddenTabs(_:)): return !tabShelf.hiddenIDs.isEmpty
        case #selector(reopenClosedTab(_:)): return tabUndo.canUndo
        case #selector(undoAction(_:)): return tabUndo.canUndo || textView?.undoManager?.canUndo == true
        case #selector(redoAction(_:)):
            return (preferTabUndo && tabUndo.canRedo) || textView?.undoManager?.canRedo == true
        default: return true
        }
    }

    func buildMenu() {
        let bar = NSMenu()
        let appItem = NSMenuItem()
        bar.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        #if !BLINKNOTE_TESTS
        appMenu.addItem(withTitle: L10n.text("check_updates"), action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "").target = owner.updaterController
        appMenu.addItem(withTitle: L10n.text("auto_updates"), action: #selector(AppDelegate.toggleAutomaticUpdates(_:)), keyEquivalent: "").target = owner
        appMenu.addItem(.separator())
        #endif
        appMenu.addItem(withTitle: L10n.text("about"), action: #selector(showAbout(_:)), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: L10n.text("settings"), action: #selector(showLanguageSettings(_:)), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.text("hide_app"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: L10n.text("hide_others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: L10n.text("show_all"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.text("quit_app"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let noteMenu = NSMenu(title: L10n.text("note_menu"))
        let noteItem = NSMenuItem(title: L10n.text("note_menu"), action: nil, keyEquivalent: "")
        noteItem.submenu = noteMenu
        bar.addItem(noteItem)
        let newWindow = noteMenu.addItem(withTitle: L10n.text("new_window"), action: #selector(AppDelegate.newWindow(_:)), keyEquivalent: "n")
        newWindow.target = owner
        newWindow.keyEquivalentModifierMask = [.command, .shift]
        noteMenu.addItem(withTitle: L10n.text("new_note_tab"), action: #selector(newTab(_:)), keyEquivalent: "n").target = self
        noteMenu.addItem(withTitle: L10n.text("new_tab"), action: #selector(newTab(_:)), keyEquivalent: "t").target = self
        noteMenu.addItem(withTitle: L10n.text("duplicate_tab"), action: #selector(duplicateActiveTab(_:)), keyEquivalent: "").target = self
        let closeTabItem = noteMenu.addItem(withTitle: L10n.text("close_tab"), action: #selector(closeTab(_:)), keyEquivalent: "w")
        closeTabItem.target = self
        let reopen = noteMenu.addItem(withTitle: L10n.text("reopen_tab"), action: #selector(reopenClosedTab(_:)), keyEquivalent: "t")
        reopen.keyEquivalentModifierMask = [.command, .shift]
        reopen.target = self
        noteMenu.addItem(withTitle: L10n.text("save_menu"), action: #selector(saveText(_:)), keyEquivalent: "s").target = self
        let next = noteMenu.addItem(withTitle: L10n.text("next_tab"), action: #selector(nextTab(_:)), keyEquivalent: "\t")
        next.target = self
        next.keyEquivalentModifierMask = [.control]
        let previous = noteMenu.addItem(withTitle: L10n.text("previous_tab"), action: #selector(previousTab(_:)), keyEquivalent: "\t")
        previous.target = self
        previous.keyEquivalentModifierMask = [.control, .shift]
        noteMenu.addItem(withTitle: L10n.text("show_hidden"), action: #selector(showHiddenTabs(_:)), keyEquivalent: "").target = self
        noteMenu.addItem(.separator())
        noteMenu.addItem(withTitle: L10n.text("clear_menu"), action: #selector(clearNote(_:)), keyEquivalent: "").target = self
        noteMenu.addItem(withTitle: L10n.text("copy_all"), action: #selector(copyAll(_:)), keyEquivalent: "").target = self

        let editMenu = NSMenu(title: L10n.text("edit"))
        let editItem = NSMenuItem(title: L10n.text("edit"), action: nil, keyEquivalent: "")
        editItem.submenu = editMenu
        bar.addItem(editItem)
        editMenu.addItem(withTitle: L10n.text("undo"), action: #selector(undoAction(_:)), keyEquivalent: "z").target = self
        let redo = editMenu.addItem(withTitle: L10n.text("redo"), action: #selector(redoAction(_:)), keyEquivalent: "z")
        redo.target = self
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.text("cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.text("copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.text("paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.text("select_all"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        let find = editMenu.addItem(withTitle: L10n.text("find_in_note"), action: #selector(NSTextView.performTextFinderAction(_:)), keyEquivalent: "f")
        find.tag = NSTextFinder.Action.showFindInterface.rawValue
        let findNext = editMenu.addItem(withTitle: L10n.text("find_next"), action: #selector(NSTextView.performTextFinderAction(_:)), keyEquivalent: "g")
        findNext.tag = NSTextFinder.Action.nextMatch.rawValue
        let findPrevious = editMenu.addItem(withTitle: L10n.text("find_previous"), action: #selector(NSTextView.performTextFinderAction(_:)), keyEquivalent: "g")
        findPrevious.tag = NSTextFinder.Action.previousMatch.rawValue
        findPrevious.keyEquivalentModifierMask = [.command, .shift]
        let findTabs = editMenu.addItem(withTitle: L10n.text("find_in_tabs"), action: #selector(findInTabs(_:)), keyEquivalent: "f")
        findTabs.target = self
        findTabs.keyEquivalentModifierMask = [.command, .shift]

        let formatMenu = NSMenu(title: L10n.text("format"))
        let formatItem = NSMenuItem(title: L10n.text("format"), action: nil, keyEquivalent: "")
        formatItem.submenu = formatMenu
        bar.addItem(formatItem)
        formatMenu.addItem(withTitle: L10n.text("bold"), action: #selector(toggleBold(_:)), keyEquivalent: "b").target = self
        formatMenu.addItem(withTitle: L10n.text("underline"), action: #selector(toggleUnderline(_:)), keyEquivalent: "u").target = self
        let checklist = formatMenu.addItem(withTitle: L10n.text("checklist"), action: #selector(toggleChecklist(_:)), keyEquivalent: "l")
        checklist.target = self
        checklist.keyEquivalentModifierMask = [.command, .shift]

        let windowMenu = NSMenu(title: L10n.text("window"))
        let windowItem = NSMenuItem(title: L10n.text("window"), action: nil, keyEquivalent: "")
        windowItem.submenu = windowMenu
        bar.addItem(windowItem)
        windowMenu.addItem(withTitle: L10n.text("minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: L10n.text("zoom"), action: #selector(NSWindow.zoom(_:)), keyEquivalent: "")
        let closeWindow = windowMenu.addItem(withTitle: L10n.text("close_window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        closeWindow.keyEquivalentModifierMask = [.command, .option]
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: L10n.text("always_on_top"), action: #selector(toggleAlwaysOnTop(_:)), keyEquivalent: "").target = self
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = bar
    }

    @objc func toggleBold(_ sender: Any?) {
        textView?.toggleStyle(bold: true)
        window?.makeFirstResponder(textView)
        updateFormatButtons()
    }

    @objc func toggleUnderline(_ sender: Any?) {
        textView?.toggleStyle(bold: false)
        window?.makeFirstResponder(textView)
        updateFormatButtons()
    }

    @objc func toggleChecklist(_ sender: Any?) {
        textView?.toggleChecklist()
        window?.makeFirstResponder(textView)
    }

    func windowDidResignKey(_ notification: Notification) {
        tabShelf.cancelReorder()
    }

    @objc private func showLanguageSettings(_ sender: Any?) {
        guard window.attachedSheet == nil else { return }
        let choices = [("", L10n.text("system_language"))] + L10n.options.map { ($0.code, $0.name) }
        let current = UserDefaults.standard.string(forKey: L10n.preferenceKey) ?? ""
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 28), pullsDown: false)
        picker.addItems(withTitles: choices.map { $0.1 })
        picker.selectItem(at: choices.firstIndex { $0.0 == current } ?? 0)
        picker.setAccessibilityLabel(L10n.text("language"))

        let dialog = NSAlert()
        dialog.messageText = L10n.text("language")
        dialog.informativeText = L10n.text("restart_language")
        dialog.accessoryView = picker
        dialog.addButton(withTitle: L10n.text("save"))
        dialog.addButton(withTitle: L10n.text("cancel"))
        dialog.beginSheetModal(for: window) { response in
            let index = picker.indexOfSelectedItem
            guard response == .alertFirstButtonReturn, choices.indices.contains(index) else { return }
            let code = choices[index].0
            if code.isEmpty {
                UserDefaults.standard.removeObject(forKey: L10n.preferenceKey)
            } else {
                UserDefaults.standard.set(code, forKey: L10n.preferenceKey)
            }
        }
    }

    @objc func copyAll(_ sender: Any?) {
        copyContents(to: .general)
        window.makeFirstResponder(textView)
    }

    func copyContents(to pasteboard: NSPasteboard) {
        guard !textView.string.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(textView.string, forType: .string)
    }

    @objc func clearNote(_ sender: Any?) {
        guard !textView.string.isEmpty else {
            window.makeFirstResponder(textView)
            return
        }
        guard confirmDiscard(L10n.text("clear_confirm"), detail: L10n.text("clear_undo"), button: L10n.text("clear_all")) else { return }
        window.makeFirstResponder(textView)
        textView.unmarkText()
        textView.breakUndoCoalescing()
        textView.insertText("", replacementRange: NSRange(location: 0, length: (textView.string as NSString).length))
        textView.breakUndoCoalescing()
        textView.undoManager?.setActionName(L10n.text("clear_done"))
    }

    fileprivate func confirmDiscard(_ title: String, detail: String, button: String) -> Bool {
        if let confirmationHandler { return confirmationHandler() }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: L10n.text("cancel")).keyEquivalent = "\r"
        alert.addButton(withTitle: button)
        return alert.runModal() == .alertSecondButtonReturn
    }

    func windowDidBecomeMain(_ notification: Notification) { owner.focus(self) }

    func windowWillClose(_ notification: Notification) {
        tabShelf.cancelReorder()
        owner.closed(self)
    }

    func windowWillMove(_ notification: Notification) {
        if NSEvent.pressedMouseButtons & 1 != 0 {
            window.beginWindowDrag(at: NSEvent.mouseLocation)
        }
    }

    func windowDidMove(_ notification: Notification) {
        let dragging = NSEvent.pressedMouseButtons & 1 != 0 || NSApp.currentEvent?.type == .leftMouseUp
        window.updatePlacement(allowDragRestore: dragging)
    }

    func windowDidResize(_ notification: Notification) { window.updatePlacement() }
    func windowDidEndLiveResize(_ notification: Notification) { window.updatePlacement() }

    func windowWillEnterFullScreen(_ notification: Notification) { window.setFullScreenTransition(true) }
    func windowDidEnterFullScreen(_ notification: Notification) { window.setFullScreenTransition(false) }
    func windowWillExitFullScreen(_ notification: Notification) { window.setFullScreenTransition(true) }
    func windowDidExitFullScreen(_ notification: Notification) { window.setFullScreenTransition(false) }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { self.window.setFullScreenTransition(false) }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { self.window.setFullScreenTransition(false) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if textView != nil { finishEditing() }
        return true
    }

    @objc private func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(string: L10n.text("credits"))
        ])
    }
}
