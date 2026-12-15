import AppKit

/// Fits the selected tab and its neighbors in one row and puts the rest in a popover.
final class TabShelf: NSView, NSPopoverDelegate {
    private struct Reorder {
        let surface: NSView
        let vertical: Bool
        let tab: NoteTab
        let originalTabs: [NoteTab]
        let slots: [NSRect]
        let originalIndex: Int
        let grabOffset: CGFloat
        var destination: Int
    }

    var onDetach: ((UUID, NSPoint) -> Void)?
    private var preview: NSPanel?
    private var addButton: NSButton?

    private var searchButton: NSButton?

    func installControls(add: NSButton, search: NSButton) {
        addButton = add
        searchButton = search
        add.identifier = NSUserInterfaceItemIdentifier("addTab")
        for button in [add, search] {
            button.translatesAutoresizingMaskIntoConstraints = true
            button.setFrameSize(NSSize(width: 30, height: 24))
            addSubview(button)
        }
    }

    private let spacing: CGFloat = 5
    private let inset: CGFloat = 10
    private let minTabWidth: CGFloat = 112
    private let overflowWidth: CGFloat = 65
    private let overflowButton = NSButton(title: "", target: nil, action: nil)
    private let popover = NSPopover()
    private var notes: [Note] = []
    private var tabs: [UUID: NoteTab] = [:]
    private var selectedID: UUID?
    private var firstVisibleIndex = 0
    private var reorder: Reorder?
    private var committingOverflowOrder = false
    private(set) var hiddenIDs: [UUID] = []
    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?
    var onDuplicate: ((UUID) -> Void)?
    var onMove: ((UUID, UUID, Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        overflowButton.target = self
        overflowButton.action = #selector(toggleOverflow(_:))
        overflowButton.bezelStyle = .rounded
        overflowButton.image = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        overflowButton.imagePosition = .imageLeading
        overflowButton.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        overflowButton.identifier = NSUserInterfaceItemIdentifier("hiddenTabs")
        overflowButton.isHidden = true
        addSubview(overflowButton)
        popover.behavior = .transient
        popover.delegate = self
    }

    required init?(coder: NSCoder) { nil }

    func update(notes: [Note], selectedID: UUID, animated: Bool) {
        cancelReorder()
        self.notes = notes
        self.selectedID = selectedID
        let ids = Set(notes.map(\.id))
        for id in Array(tabs.keys) where !ids.contains(id) {
            guard let tab = tabs.removeValue(forKey: id) else { continue }
            tab.isClosing = true
            if animated, NoteMotion.allowed, window?.isVisible == true, tab.superview != nil {
                NoteMotion.exitTab(tab)
            } else {
                tab.removeFromSuperview()
            }
        }
        placeTabs(animated: animated)
    }

    func updateTitle(for note: Note) {
        if let index = notes.firstIndex(where: { $0.id == note.id }) { notes[index] = note }
        if let tab = tabs[note.id], tab.titleButton.title != note.title { tab.setTitle(note.title) }
        if popover.isShown { updateOverflowContent() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        placeTabs(animated: false)
    }

    private func placeTabs(animated: Bool) {
        guard reorder?.surface !== self, !notes.isEmpty, bounds.width > 2 * inset else { return }
        let reserve: CGFloat = addButton == nil ? 0 : 2 * (30 + spacing)
        let available = bounds.width - 2 * inset - reserve
        guard available > 0 else { return }
        let fullCapacity = max(1, Int((available + spacing) / (minTabWidth + spacing)))
        let needsOverflow = notes.count > fullCapacity
        let rowWidth = max(1, available - (needsOverflow ? overflowWidth + spacing : 0))
        let count = min(notes.count, max(1, Int((rowWidth + spacing) / (minTabWidth + spacing))))
        let selectedIndex = notes.firstIndex { $0.id == selectedID } ?? 0
        firstVisibleIndex = min(firstVisibleIndex, notes.count - count, selectedIndex)
        firstVisibleIndex = max(firstVisibleIndex, selectedIndex - count + 1)
        let visible = notes[firstVisibleIndex ..< firstVisibleIndex + count]
        let visibleIDs = Set(visible.map(\.id))
        for (id, tab) in tabs where !visibleIDs.contains(id) { tab.removeFromSuperview() }

        let width = min(NoteTab.size.width, floor((rowWidth - CGFloat(count - 1) * spacing) / CGFloat(count)))
        var x = inset
        var visibleTabs: [NoteTab] = []
        for note in visible {
            let tab = tabs[note.id] ?? makeTab(note, surface: self, vertical: false)
            tabs[note.id] = tab
            visibleTabs.append(tab)
            let wasVisible = tab.superview != nil
            if !wasVisible { addSubview(tab, positioned: .below, relativeTo: overflowButton) }
            let origin = NSPoint(x: x, y: (bounds.height - NoteTab.size.height) / 2)
            if origin != tab.frame.origin {
                NoteMotion.moveTab(tab, to: origin, animated: animated && wasVisible)
            }
            tab.setFrameSize(NSSize(width: width, height: NoteTab.size.height))
            tab.isSelected = note.id == selectedID
            if animated && !wasVisible { NoteMotion.enterTab(tab) }
            x += width + spacing
        }
        // Keep keyboard and accessibility traversal in the same order as the visible slots.
        var orderedSubviews: [NSView] = visibleTabs + subviews.filter { ($0 as? NoteTab)?.isClosing == true } + [overflowButton]
        if let addButton, let searchButton {
            let right = bounds.width - inset - 30
            let pinned = needsOverflow || x >= right - 30 - spacing || width < NoteTab.size.width
            let y = (bounds.height - 24) / 2
            let controls = pinned ? [searchButton, addButton] : [addButton, searchButton]
            orderedSubviews.append(contentsOf: controls)
            let left = pinned ? right - 30 - spacing : x
            for (button, originX) in zip(controls, [left, right]) where button.frame.origin != NSPoint(x: originX, y: y) {
                NoteMotion.moveTab(button, to: NSPoint(x: originX, y: y), animated: animated)
            }
        }
        if subviews != orderedSubviews { subviews = orderedSubviews }

        let oldHiddenIDs = hiddenIDs
        hiddenIDs = notes.lazy.map(\.id).filter { !visibleIDs.contains($0) }
        overflowButton.isHidden = hiddenIDs.isEmpty
        if !hiddenIDs.isEmpty {
            let countText = hiddenIDs.count > 99 ? "99+" : "+\(hiddenIDs.count)"
            let label = L10n.format("hidden_label", Int64(hiddenIDs.count))
            overflowButton.title = countText
            overflowButton.toolTip = label
            overflowButton.setAccessibilityLabel(label)
            overflowButton.frame = NSRect(x: bounds.width - inset - reserve - overflowWidth,
                                          y: (bounds.height - 24) / 2, width: overflowWidth, height: 24)
        }
        if popover.isShown, hiddenIDs != oldHiddenIDs,
           !committingOverflowOrder || Set(hiddenIDs) != Set(oldHiddenIDs) {
            updateOverflowContent()
        }
    }

    private func makeTab(_ note: Note, surface: NSView, vertical: Bool) -> NoteTab {
        let id = note.id
        let tab = NoteTab(title: note.title, onSelect: { [weak self] in
            self?.popover.close()
            self?.onSelect?(id)
        }, onClose: { [weak self] in
            self?.popover.close()
            self?.onClose?(id)
        })
        tab.noteID = id
        tab.onDuplicate = { [weak self] in
            self?.popover.close()
            self?.onDuplicate?(id)
        }
        tab.titleButton.trackTabDrag = { [weak self, weak surface, weak tab] event in
            guard let self, let surface, let tab, tab.superview === surface, !tab.isClosing else { return }
            switch event {
            case let .began(point): self.beginReorder(tab, at: point, on: surface, vertical: vertical)
            case let .moved(point): self.previewReorder(tab, at: point)
            case let .ended(point): self.finishReorder(tab, at: point)
            }
        }
        return tab
    }

    private func beginReorder(_ tab: NoteTab, at point: NSPoint, on surface: NSView, vertical: Bool) {
        cancelReorder()
        let candidates = surface.subviews.compactMap { $0 as? NoteTab }
            .filter { !$0.isClosing }
            .sorted { vertical ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
        guard let index = candidates.firstIndex(of: tab), (candidates.count > 1 || onDetach != nil) else { return }
        let local = surface.convert(point, from: nil)
        let origin = NoteMotion.displayedOrigin(of: tab)
        reorder = Reorder(surface: surface, vertical: vertical, tab: tab, originalTabs: candidates,
                          slots: candidates.map(\.frame), originalIndex: index,
                          grabOffset: vertical ? local.y - origin.y : local.x - origin.x, destination: index)
        tab.isDragging = true
        NoteMotion.moveTab(tab, to: origin, animated: false)
    }

    private func outsidePoint(_ drag: Reorder, _ point: NSPoint) -> NSPoint? {
        guard onDetach != nil, let window, let source = drag.surface.window else { return nil }
        let screen = source.convertPoint(toScreen: point)
        return window.frame.contains(screen) ? nil : screen
    }

    private func hidePreview() {
        preview?.orderOut(nil)
        preview = nil
        reorder?.tab.alphaValue = 1
    }

    private func showPreview(_ tab: NoteTab, at point: NSPoint) {
        if preview == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 248, height: 126),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.ignoresMouseEvents = true
            panel.level = .floating
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            let card = NSVisualEffectView(frame: panel.contentView!.bounds)
            card.material = .popover
            card.state = .active
            card.wantsLayer = true
            card.layer?.cornerRadius = 13
            card.layer?.masksToBounds = true
            let title = NSTextField(labelWithString: tab.titleButton.title)
            title.font = .systemFont(ofSize: 13, weight: .semibold)
            title.lineBreakMode = .byTruncatingTail
            title.frame = NSRect(x: 14, y: 90, width: 220, height: 20)
            card.addSubview(title)
            let body = NSTextField(wrappingLabelWithString: String(notes.first { $0.id == tab.noteID }?.text.prefix(180) ?? ""))
            body.textColor = .secondaryLabelColor
            body.frame = NSRect(x: 14, y: 12, width: 220, height: 67)
            card.addSubview(body)
            panel.contentView = card
            preview = panel
            tab.alphaValue = 0.4
            NoteMotion.enterTab(card)
        }
        preview?.setFrameTopLeftPoint(NSPoint(x: point.x - 84, y: point.y + 22))
        if preview?.isVisible == false { preview?.orderFront(nil) }
    }

    private func previewReorder(_ tab: NoteTab, at point: NSPoint) {
        guard var drag = reorder, drag.tab === tab, let first = drag.slots.first, let last = drag.slots.last else { return }
        if let screen = outsidePoint(drag, point) {
            showPreview(tab, at: screen)
            return
        }
        if preview != nil { hidePreview() }
        let local = drag.surface.convert(point, from: nil)
        let source = drag.slots[drag.originalIndex]
        let origin: NSPoint
        let center: CGFloat
        if drag.vertical {
            let y = min(max(local.y - drag.grabOffset, first.minY), last.minY)
            origin = NSPoint(x: source.minX, y: y)
            center = y + source.height / 2
        } else {
            let x = min(max(local.x - drag.grabOffset, first.minX), last.minX)
            origin = NSPoint(x: x, y: source.minY)
            center = x + source.width / 2
        }
        tab.setFrameOrigin(origin)

        // Use the fixed slots so a moving neighbor cannot immediately reverse a swap.
        let destination = zip(drag.slots, drag.slots.dropFirst()).prefix { earlier, later in
            let midpoint = drag.vertical ? (earlier.midY + later.midY) / 2 : (earlier.midX + later.midX) / 2
            return center > midpoint
        }.count
        guard destination != drag.destination else { return }
        drag.destination = destination
        reorder = drag
        var order = drag.originalTabs
        order.remove(at: drag.originalIndex)
        order.insert(tab, at: destination)
        for (neighbor, slot) in zip(order, drag.slots) where neighbor !== tab && neighbor.frame.origin != slot.origin {
            NoteMotion.moveTab(neighbor, to: slot.origin, animated: true)
        }
    }

    private func finishReorder(_ tab: NoteTab, at point: NSPoint) {
        guard let drag = reorder, drag.tab === tab else { return }
        if let screen = outsidePoint(drag, point), let id = tab.noteID {
            cancelReorder()
            popover.close()
            onDetach?(id, screen)
            return
        }
        previewReorder(tab, at: point)
        guard let drag = reorder else { return }
        reorder = nil
        tab.isDragging = false
        NoteMotion.moveTab(tab, to: drag.slots[drag.destination].origin, animated: true)
        if drag.originalIndex != drag.destination, let id = tab.noteID,
           let anchor = drag.originalTabs[drag.destination].noteID {
            if drag.vertical {
                drag.surface.subviews = drag.originalTabs.sorted { $0.frame.minY < $1.frame.minY }
            }
            committingOverflowOrder = drag.vertical
            onMove?(id, anchor, drag.destination > drag.originalIndex)
            committingOverflowOrder = false
        }
        if drag.surface === self { placeTabs(animated: true) }
    }

    func cancelReorder() {
        hidePreview()
        guard let drag = reorder else { return }
        reorder = nil
        drag.tab.isDragging = false
        for (tab, slot) in zip(drag.originalTabs, drag.slots) where tab.frame.origin != slot.origin {
            NoteMotion.moveTab(tab, to: slot.origin, animated: true)
        }
    }

    @objc func toggleOverflow(_ sender: Any?) {
        guard !hiddenIDs.isEmpty else { return }
        if popover.isShown {
            popover.close()
            return
        }
        updateOverflowContent()
        popover.animates = NoteMotion.allowed
        popover.show(relativeTo: overflowButton.bounds, of: overflowButton, preferredEdge: .minY)
    }

    func popoverWillClose(_ notification: Notification) {
        if reorder?.vertical == true { cancelReorder() }
    }

    private func updateOverflowContent() {
        guard let controller = makeOverflowController() else {
            popover.close()
            return
        }
        popover.contentViewController = controller
        popover.contentSize = controller.view.frame.size
    }

    func makeOverflowController() -> NSViewController? {
        guard !hiddenIDs.isEmpty else { return nil }
        let hidden = Set(hiddenIDs)
        let items = notes.filter { hidden.contains($0.id) }
        let width: CGFloat = 286
        let lineHeight = NoteTab.size.height + 4
        let titleHeight: CGFloat = 36
        let listHeight = CGFloat(items.count) * lineHeight
        let viewport = min(listHeight, 8 * lineHeight)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: titleHeight + viewport + 8))
        let header = NSTextField(labelWithString: L10n.text("hidden_title"))
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        header.frame = NSRect(x: 14, y: viewport + 16, width: width - 28, height: 20)
        view.addSubview(header)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 8, width: width, height: viewport))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = listHeight > viewport
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        let list = FlippedTabList(frame: NSRect(x: 0, y: 0, width: width, height: listHeight))
        list.wantsLayer = true
        for (index, note) in items.enumerated() {
            let row = makeTab(note, surface: list, vertical: true)
            row.setFrameOrigin(NSPoint(x: 8, y: CGFloat(index) * lineHeight))
            row.setFrameSize(NSSize(width: width - 24, height: NoteTab.size.height))
            list.addSubview(row)
        }
        scroll.documentView = list
        view.addSubview(scroll)
        let controller = NSViewController()
        controller.view = view
        return controller
    }
}

private final class FlippedTabList: NSView {
    override var isFlipped: Bool { true }
}

struct TabSearchMatch {
    let id: UUID
    let title: String
    let range: NSRange?
    let excerpt: String?

    static func find(_ query: String, in notes: [Note]) -> [TabSearchMatch] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return notes.compactMap { note in
            let title = note.title
            if query.isEmpty {
                return TabSearchMatch(id: note.id, title: title, range: nil, excerpt: nil)
            }
            let text = ChecklistMarker.roundedText(note.text)
            let match = (text as NSString).range(of: query, options: options)
            if match.location == NSNotFound {
                guard title.range(of: query, options: options) != nil else { return nil }
                return TabSearchMatch(id: note.id, title: title, range: nil, excerpt: nil)
            }
            let hit = Range(match, in: text)
            let excerpt = hit.map { range in
                let before = text[..<range.lowerBound].suffix(22)
                let after = text[range.upperBound...].prefix(36)
                return (String(before) + text[range] + after)
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            return TabSearchMatch(id: note.id, title: title, range: match, excerpt: excerpt)
        }
    }
}

final class TabSearchController: NSViewController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let notes: [Note]
    private let field = NSSearchField()
    private let table = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: L10n.text("no_matching_tabs"))
    private var matches: [TabSearchMatch] = []
    var onChoose: ((TabSearchMatch) -> Void)?
    var onCancel: (() -> Void)?

    init(notes: [Note]) {
        self.notes = notes
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 280))
        preferredContentSize = view.frame.size
        field.placeholderString = L10n.text("find_in_tabs")
        field.setAccessibilityLabel(L10n.text("find_in_tabs"))
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false

        table.headerView = nil
        table.rowHeight = 40
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.style = .plain
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.addTableColumn(NSTableColumn(identifier: .init("match")))
        table.setAccessibilityLabel(L10n.text("find_in_tabs"))
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(chooseClickedRow)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(field)
        view.addSubview(scroll)
        view.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            field.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
        refresh()
    }

    func focusSearchField() { view.window?.makeFirstResponder(field) }

    func controlTextDidChange(_ notification: Notification) { refresh() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            choose(row: table.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)):
            onCancel?()
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard !matches.isEmpty else { return true }
            let step = selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            let row = min(max(table.selectedRow + step, 0), matches.count - 1)
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        default:
            return false
        }
        return true
    }

    private func refresh() {
        matches = TabSearchMatch.find(field.stringValue, in: notes)
        table.reloadData()
        emptyLabel.isHidden = !matches.isEmpty
        if !matches.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let match = matches[row]
        let title = NSTextField(labelWithString: match.title)
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        let labels = NSStackView(views: [title])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        if let excerpt = match.excerpt, !excerpt.isEmpty {
            let detail = NSTextField(labelWithString: excerpt)
            detail.font = .systemFont(ofSize: 11)
            detail.textColor = .secondaryLabelColor
            detail.lineBreakMode = .byTruncatingTail
            labels.addArrangedSubview(detail)
        }
        let cell = NSTableCellView()
        labels.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(labels)
        cell.textField = title
        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 7),
            labels.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -7),
            labels.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    @objc private func chooseClickedRow() { choose(row: table.clickedRow) }

    private func choose(row: Int) {
        if matches.indices.contains(row) { onChoose?(matches[row]) }
    }
}
