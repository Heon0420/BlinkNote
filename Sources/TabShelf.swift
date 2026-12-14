import AppKit

/// Fits the selected tab and its neighbors in one row and puts the rest in a popover.
final class TabShelf: NSView {
    private let spacing: CGFloat = 5
    private let inset: CGFloat = 10
    private let minTabWidth: CGFloat = 112
    private let overflowWidth: CGFloat = 65
    private let overflowButton = NSButton(title: "", target: nil, action: nil)
    private let popover = NSPopover()
    private var notes: [Note] = []
    private var tabs: [UUID: NoteTab] = [:]
    private var selectedID: UUID?
    private(set) var hiddenIDs: [UUID] = []
    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?
    var onMove: ((UUID, UUID, Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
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
    }

    required init?(coder: NSCoder) { nil }

    func update(notes: [Note], selectedID: UUID, animated: Bool) {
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
        guard !notes.isEmpty, bounds.width > 2 * inset else { return }
        let available = bounds.width - 2 * inset
        let fullCapacity = max(1, Int((available + spacing) / (minTabWidth + spacing)))
        let needsOverflow = notes.count > fullCapacity
        let rowWidth = max(1, available - (needsOverflow ? overflowWidth + spacing : 0))
        let count = min(notes.count, max(1, Int((rowWidth + spacing) / (minTabWidth + spacing))))
        let selectedIndex = notes.firstIndex { $0.id == selectedID } ?? 0
        let startIndex = max(0, selectedIndex - count + 1)
        let visible = notes[startIndex ..< startIndex + count]
        let visibleIDs = Set(visible.map(\.id))
        for (id, tab) in tabs where !visibleIDs.contains(id) { tab.removeFromSuperview() }

        let width = min(NoteTab.size.width, floor((rowWidth - CGFloat(count - 1) * spacing) / CGFloat(count)))
        var x = inset
        for note in visible {
            let tab = tabs[note.id] ?? makeTab(note, surface: self, vertical: false)
            tabs[note.id] = tab
            let oldX = tab.frame.minX
            let wasVisible = tab.superview != nil
            if !wasVisible { addSubview(tab, positioned: .below, relativeTo: overflowButton) }
            tab.setFrameOrigin(NSPoint(x: x, y: (bounds.height - NoteTab.size.height) / 2))
            tab.setFrameSize(NSSize(width: width, height: NoteTab.size.height))
            tab.isSelected = note.id == selectedID
            if animated && !wasVisible { NoteMotion.enterTab(tab) }
            if animated && wasVisible && oldX != x { NoteMotion.slideTab(tab, from: oldX - x) }
            x += width + spacing
        }

        let oldHiddenIDs = hiddenIDs
        hiddenIDs = notes.lazy.map(\.id).filter { !visibleIDs.contains($0) }
        overflowButton.isHidden = hiddenIDs.isEmpty
        if !hiddenIDs.isEmpty {
            let countText = hiddenIDs.count > 99 ? "99+" : "+\(hiddenIDs.count)"
            let label = L10n.format("hidden_label", Int64(hiddenIDs.count))
            overflowButton.title = countText
            overflowButton.toolTip = label
            overflowButton.setAccessibilityLabel(label)
            overflowButton.frame = NSRect(x: bounds.width - inset - overflowWidth,
                                          y: (bounds.height - 28) / 2, width: overflowWidth, height: 28)
        }
        if popover.isShown, hiddenIDs != oldHiddenIDs { updateOverflowContent() }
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
        tab.titleButton.trackTabDrag = { [weak self, weak surface] point, dropped in
            guard let self, let surface else { return }
            self.trackReorder(id: id, point: point, on: surface, vertical: vertical, dropped: dropped)
        }
        return tab
    }

    private func trackReorder(id: UUID, point: NSPoint, on surface: NSView, vertical: Bool, dropped: Bool) {
        let local = surface.convert(point, from: nil)
        let visible = surface.visibleRect
        let candidates = surface.subviews.compactMap { $0 as? NoteTab }.filter { !$0.isClosing }
        for tab in candidates { if tab.dropEdge != nil { tab.dropEdge = nil } }
        guard visible.contains(local),
              let target = candidates.first(where: { $0.frame.insetBy(dx: -2, dy: -2).contains(local) }),
              let anchor = target.noteID, anchor != id else { return }
        let after = vertical ? local.y >= target.frame.midY : local.x >= target.frame.midX
        if dropped {
            onMove?(id, anchor, after)
        } else {
            target.dropEdge = vertical ? (after ? .minY : .maxY) : (after ? .maxX : .minX)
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
        let lineHeight: CGFloat = 36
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
