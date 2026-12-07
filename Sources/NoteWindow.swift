import AppKit

/// Remembers the last floating window, including when an external tiler fills the desktop.
struct WindowPlacement {
    private(set) var floatingFrame: NSRect?
    private(set) var filled = false
    private var drag: (frame: NSRect, pointer: NSPoint)?

    mutating func observe(_ frame: NSRect, desktop: NSRect, display: NSRect) {
        filled = Self.fills(frame.size, desktop.size) || Self.fills(frame.size, display.size)
        if !filled {
            floatingFrame = frame
            drag = nil
        }
    }

    mutating func beginDrag(frame: NSRect, pointer: NSPoint) {
        if drag == nil, filled, floatingFrame != nil { drag = (frame, pointer) }
    }

    mutating func endDrag() { drag = nil }

    mutating func restoreDuringDrag(frame: NSRect, pointer: NSPoint, desktop: NSRect) -> NSRect? {
        guard let drag, let floatingFrame else { return nil }
        // A native tiler can restore the size itself. Never replace its result.
        guard abs(frame.width - drag.frame.width) <= 2, abs(frame.height - drag.frame.height) <= 2 else {
            self.drag = nil
            return nil
        }
        let frameTravel = hypot(frame.minX - drag.frame.minX, frame.minY - drag.frame.minY)
        let pointerTravel = hypot(pointer.x - drag.pointer.x, pointer.y - drag.pointer.y)
        guard max(frameTravel, pointerTravel) >= 6 else { return nil }
        self.drag = nil
        let proportion = min(1, max(0, (drag.pointer.x - drag.frame.minX) / drag.frame.width))
        let titleOffset = max(0, drag.frame.maxY - drag.pointer.y)
        let restored = NSRect(x: pointer.x - proportion * floatingFrame.width,
                              y: pointer.y + titleOffset - floatingFrame.height,
                              width: floatingFrame.width, height: floatingFrame.height)
        return Self.fit(restored, inside: desktop)
    }

    func zoomTarget(desktop: NSRect) -> NSRect? {
        if !filled { return desktop }
        return floatingFrame.map { Self.fit($0, inside: desktop) }
    }

    private static func fills(_ size: NSSize, _ available: NSSize) -> Bool {
        // Allow the margins left by system tiling and other window managers.
        let horizontalGap = available.width - size.width
        let verticalGap = available.height - size.height
        return (-12...44).contains(horizontalGap) && (-12...44).contains(verticalGap)
    }

    private static func fit(_ frame: NSRect, inside area: NSRect) -> NSRect {
        let width = min(frame.width, area.width)
        let height = min(frame.height, area.height)
        return NSRect(x: min(max(frame.minX, area.minX), area.maxX - width),
                      y: min(max(frame.minY, area.minY), area.maxY - height), width: width, height: height)
    }
}

final class NoteWindow: NSWindow {
    private var placement = WindowPlacement()
    private var transitioningFullScreen = false
    private var applyingPlacement = false
    private var beganTitleDrag = false

    private var isDesktopWindow: Bool {
        !transitioningFullScreen && !styleMask.contains(.fullScreen)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            beganTitleDrag = event.clickCount == 1 && inTitleBar(event.locationInWindow)
            placement.endDrag()
            if beganTitleDrag { beginWindowDrag(at: convertPoint(toScreen: event.locationInWindow)) }
        }
        super.sendEvent(event)
        if (event.type == .leftMouseDown || event.type == .leftMouseDragged), beganTitleDrag {
            updatePlacement(allowDragRestore: true)
            // AppKit can handle a complete title-bar drag inside the initial mouse-down.
            if NSEvent.pressedMouseButtons & 1 == 0 { endTitleDrag() }
        } else if event.type == .leftMouseUp {
            updatePlacement(allowDragRestore: beganTitleDrag)
            endTitleDrag()
        }
    }

    private func endTitleDrag() {
        beganTitleDrag = false
        placement.endDrag()
    }

    private func inTitleBar(_ point: NSPoint) -> Bool {
        guard isDesktopWindow, point.y >= contentLayoutRect.maxY, point.y < frame.height else { return false }
        return [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].allSatisfy { type in
            guard let button = standardWindowButton(type), !button.isHidden else { return true }
            return !button.convert(button.bounds, to: nil).insetBy(dx: -3, dy: -3).contains(point)
        }
    }

    func beginWindowDrag(at pointer: NSPoint) {
        guard isDesktopWindow, !applyingPlacement, !inLiveResize else { return }
        if let screen = screen ?? NSScreen.main {
            placement.observe(frame, desktop: screen.visibleFrame, display: screen.frame)
            placement.beginDrag(frame: frame, pointer: pointer)
            beganTitleDrag = true
        }
    }

    func updatePlacement(allowDragRestore: Bool = false, pointer: NSPoint = NSEvent.mouseLocation) {
        guard isDesktopWindow, !applyingPlacement, let screen = screen ?? NSScreen.main else { return }
        if allowDragRestore, !inLiveResize {
            let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? screen
            if let restored = placement.restoreDuringDrag(frame: frame, pointer: pointer, desktop: targetScreen.visibleFrame) {
                applyPlacement(restored)
                placement.observe(frame, desktop: targetScreen.visibleFrame, display: targetScreen.frame)
                return
            }
        }
        placement.observe(frame, desktop: screen.visibleFrame, display: screen.frame)
    }

    override func zoom(_ sender: Any?) {
        guard isDesktopWindow, let screen = screen ?? NSScreen.main else { return }
        placement.endDrag()
        updatePlacement()
        guard let target = placement.zoomTarget(desktop: screen.visibleFrame) else { return }
        applyPlacement(target)
        updatePlacement()
    }

    private func applyPlacement(_ target: NSRect) {
        applyingPlacement = true
        setFrame(target, display: true)
        applyingPlacement = false
    }

    func setFullScreenTransition(_ transitioning: Bool) {
        transitioningFullScreen = transitioning
        endTitleDrag()
        if !transitioning { updatePlacement() }
    }
}
