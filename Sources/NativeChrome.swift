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

enum TabDragEvent {
    case began(NSPoint)
    case moved(NSPoint)
    case ended(NSPoint)
}

final class TabTitleButton: NSButton {
    var trackTabDrag: ((TabDragEvent) -> Void)?
    private var mouseDownPoint: NSPoint?
    private var dragging = false

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, trackTabDrag != nil else { super.mouseDown(with: event); return }
        mouseDownPoint = event.locationInWindow
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let initial = mouseDownPoint else { return }
        let point = event.locationInWindow
        if !dragging {
            guard hypot(point.x - initial.x, point.y - initial.y) >= 5 else { return }
            dragging = true
            trackTabDrag?(.began(initial))
        }
        trackTabDrag?(.moved(point))
    }

    override func mouseUp(with event: NSEvent) {
        guard mouseDownPoint != nil else { return }
        mouseDownPoint = nil
        let point = event.locationInWindow
        if dragging {
            dragging = false
            trackTabDrag?(.ended(point))
        } else if let tab = superview, tab.bounds.contains(tab.convert(point, from: nil)) {
            performClick(nil)
        }
    }
}

final class NoteTab: NSView {
    static let size = NSSize(width: 148, height: 28)
    let titleButton = TabTitleButton(frame: .zero)
    var noteID: UUID?
    var onDuplicate: (() -> Void)?
    var isDragging = false {
        didSet {
            layer?.zPosition = isDragging ? 1 : 0
            needsDisplay = true
        }
    }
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
        wantsLayer = true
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
        let tabMenu = NSMenu()
        tabMenu.addItem(withTitle: L10n.text("duplicate_tab"), action: #selector(duplicateTab), keyEquivalent: "").target = self
        menu = tabMenu
        titleButton.menu = tabMenu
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
        titleButton.frame = NSRect(x: 20, y: 1, width: max(0, closeX - 21), height: bounds.height - 2)
        closeButton.frame = NSRect(x: closeX, y: (bounds.height - 24) / 2, width: 24, height: 24)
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

    @objc private func duplicateTab() {
        if !isClosing { onDuplicate?() }
    }

    override func mouseDown(with event: NSEvent) {
        guard !isClosing else { return }
        titleButton.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) { titleButton.mouseDragged(with: event) }
    override func mouseUp(with event: NSEvent) { titleButton.mouseUp(with: event) }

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
        let fill: NSColor
        if isDragging {
            fill = NSColor.windowBackgroundColor.blended(withFraction: 0.20, of: accent) ?? .controlBackgroundColor
        } else {
            fill = isSelected ? accent.withAlphaComponent(0.16) : NSColor.labelColor.withAlphaComponent(hovering ? 0.105 : 0.042)
        }
        fill.setFill()
        shape.fill()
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
    private static let tabMovement = "tabMovement"
    static var allowed: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func enterTab(_ view: NSView) {
        animate(view, keyPath: "opacity", from: 0.25, to: 1, duration: 0.16)
        animate(view, keyPath: "transform.translation.y", from: -4, to: 0, duration: 0.16)
    }

    static func displayedOrigin(of tab: NoteTab) -> NSPoint {
        guard let transform = tab.layer?.presentation()?.transform else { return tab.frame.origin }
        return NSPoint(x: tab.frame.minX + transform.m41,
                       y: tab.frame.minY + (tab.superview?.isFlipped == true ? -transform.m42 : transform.m42))
    }

    static func moveTab(_ tab: NoteTab, to origin: NSPoint, animated: Bool) {
        let previous = displayedOrigin(of: tab)
        tab.layer?.removeAnimation(forKey: tabMovement)
        tab.layer?.removeAnimation(forKey: "transform.translation.y")
        tab.setFrameOrigin(origin)
        guard animated, allowed, previous != origin else { return }
        let dx = previous.x - origin.x
        let dy = (previous.y - origin.y) * (tab.superview?.isFlipped == true ? -1 : 1)
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = NSValue(caTransform3D: CATransform3DMakeTranslation(dx, dy, 0))
        animation.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        animation.duration = 0.20
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        tab.layer?.add(animation, forKey: tabMovement)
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
