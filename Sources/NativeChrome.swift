import AppKit
import QuartzCore

final class ChromeSurface: NSView {
    private let tint: CGFloat

    init(tint: CGFloat) {
        self.tint = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { nil }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let base = NSColor.windowBackgroundColor
        let fill = base.blended(withFraction: tint, of: .controlAccentColor) ?? base
        fill.setFill()
        dirtyRect.intersection(bounds).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

final class ChromeRule: NSView {
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 1).isActive = true
    }

    required init?(coder: NSCoder) { nil }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let base = NSColor.windowBackgroundColor
        let rule = base.blended(withFraction: 0.14, of: .labelColor) ?? base
        rule.setFill()
        dirtyRect.intersection(bounds).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

final class TabTitleButton: NSButton {
    var trackTabDrag: ((NSPoint, Bool) -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let trackTabDrag else { super.mouseDown(with: event); return }
        let initial = event.locationInWindow
        var dragging = false
        while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp],
                                         until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            let point = next.locationInWindow
            if next.type == .leftMouseUp {
                if dragging { trackTabDrag(point, true) }
                else if bounds.contains(convert(point, from: nil)) { performClick(nil) }
                return
            }
            if !dragging { dragging = hypot(point.x - initial.x, point.y - initial.y) >= 5 }
            if dragging { trackTabDrag(point, false) }
        }
    }
}

final class NoteTab: NSView {
    static let size = NSSize(width: 148, height: 32)
    let titleButton = TabTitleButton(frame: .zero)
    var noteID: UUID?
    var dropEdge: NSRectEdge? { didSet { needsDisplay = true } }
    let closeButton = NSButton(title: "", target: nil, action: nil)
    private let onSelect: () -> Void
    private let onClose: () -> Void
    private var hoverTrackingArea: NSTrackingArea?
    private var hovering = false
    var isClosing = false

    var isSelected = false {
        didSet {
            titleButton.state = isSelected ? .on : .off
            titleButton.font = .systemFont(ofSize: 12, weight: isSelected ? .semibold : .medium)
            needsDisplay = true
        }
    }

    init(title: String, onSelect: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.onSelect = onSelect
        self.onClose = onClose
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        setAccessibilityElement(false)

        titleButton.target = self
        titleButton.action = #selector(selectTab)
        titleButton.setButtonType(.pushOnPushOff)
        titleButton.isBordered = false
        titleButton.alignment = .left
        titleButton.font = .systemFont(ofSize: 12, weight: .medium)
        titleButton.cell?.lineBreakMode = .byTruncatingTail
        addSubview(titleButton)

        closeButton.target = self
        closeButton.action = #selector(closeTab)
        closeButton.bezelStyle = .inline
        closeButton.imagePosition = .imageOnly
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        closeButton.contentTintColor = .labelColor
        addSubview(closeButton)
        setTitle(title)
        layoutButtons()
    }

    required init?(coder: NSCoder) { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutButtons()
    }

    private func layoutButtons() {
        let closeX = max(0, bounds.width - 27)
        titleButton.frame = NSRect(x: 20, y: 2, width: max(0, closeX - 21), height: 28)
        closeButton.frame = NSRect(x: closeX, y: 4, width: 24, height: 24)
    }

    func setTitle(_ title: String) {
        titleButton.title = title
        titleButton.setAccessibilityLabel(title)
        titleButton.toolTip = title
        let closeLabel = L10n.format("tab_close_label", title)
        closeButton.toolTip = closeLabel
        closeButton.setAccessibilityLabel(closeLabel)
    }

    @objc private func selectTab() {
        guard !isClosing else { return }
        onSelect()
    }

    @objc private func closeTab() {
        guard !isClosing else { return }
        onClose()
    }

    override func mouseDown(with event: NSEvent) { selectTab() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isClosing ? nil : super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor.controlAccentColor
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        let fill = isSelected ? accent.withAlphaComponent(0.16) : NSColor.labelColor.withAlphaComponent(hovering ? 0.105 : 0.042)
        fill.setFill()
        shape.fill()
        if let dropEdge {
            let line: NSRect
            switch dropEdge {
            case .minX: line = NSRect(x: 0, y: 4, width: 3, height: bounds.height - 8)
            case .maxX: line = NSRect(x: bounds.width - 3, y: 4, width: 3, height: bounds.height - 8)
            case .maxY: line = NSRect(x: 5, y: bounds.height - 3, width: bounds.width - 10, height: 3)
            default: line = NSRect(x: 5, y: 0, width: bounds.width - 10, height: 3)
            }
            accent.setFill()
            NSBezierPath(roundedRect: line, xRadius: 1.5, yRadius: 1.5).fill()
        }
        if isSelected {
            let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            accent.withAlphaComponent(highContrast ? 0.85 : 0.46).setStroke()
            shape.stroke()
            accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: 9, y: bounds.midY - 2.5, width: 5, height: 5)).fill()
        }
    }
}

@MainActor
enum NoteMotion {
    static var allowed: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func enterTab(_ view: NSView) {
        animate(view, keyPath: "opacity", from: 0.25, to: 1, duration: 0.16)
        animate(view, keyPath: "transform.translation.y", from: -4, to: 0, duration: 0.16)
    }

    static func slideTab(_ view: NSView, from offset: CGFloat) {
        animate(view, keyPath: "transform.translation.x", from: offset, to: 0, duration: 0.16)
    }

    static func exitTab(_ tab: NoteTab) {
        tab.titleButton.isEnabled = false
        tab.closeButton.isEnabled = false
        tab.setAccessibilityHidden(true)
        tab.wantsLayer = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            tab.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor in
                tab.removeFromSuperview()
            }
        }
    }

    static func switchEditor(_ view: NSView) {
        animate(view, keyPath: "opacity", from: 0.82, to: 1, duration: 0.12)
    }

    private static func animate(_ view: NSView, keyPath: String, from: CGFloat, to: CGFloat, duration: CFTimeInterval) {
        guard allowed else { return }
        view.wantsLayer = true
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        view.layer?.add(animation, forKey: keyPath)
    }
}
