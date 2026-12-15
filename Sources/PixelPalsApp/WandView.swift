import AppKit
import PixelPalsCore

final class WandView: NSView {
    var action: WandAction? {
        didSet {
            if action != oldValue { needsDisplay = true }
        }
    }
    var onMove: ((CGPoint) -> Void)?
    var onEnd: (() -> Void)?
    private var dragging = false

    override var acceptsFirstResponder: Bool { true }
    override var needsPanelToBecomeKey: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let action else { return }
        if action.acceptsMovement {
            NSColor.controlAccentColor.withAlphaComponent(0.13).setFill()
            for rect in [NSRect(x: 30, y: 8, width: 42, height: 24), NSRect(x: 108, y: 8, width: 42, height: 24)] {
                NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
            }
        }
        let p = action.displayTarget
        // Keep a continuous physical fishing line during play, capture, satisfaction, and fade-out release!
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 172, y: 138))
        line.line(to: NSPoint(x: p.x, y: p.y + 8))
        NSColor.systemBrown.withAlphaComponent(0.8 * action.toyOpacity).setStroke()
        line.lineWidth = 1.5
        line.stroke()

        // When the cat's forepaw pins the feather (contact through satisfaction), occlude the upper/inner half
        // of the feather underneath the paw pad so the feather never floats on top like a sticker!
        let isPinnedUnderPaw = action.succeeded || action.pawExtension >= 0.85
        NSGraphicsContext.saveGraphicsState()
        if isPinnedUnderPaw {
            let clip = NSBezierPath()
            clip.windingRule = .evenOdd
            clip.appendRect(bounds)
            let pawShift: CGFloat = action.side < 0 ? 3.0 : -3.0
            clip.appendOval(in: NSRect(x: p.x + pawShift - 8.5, y: p.y - 1.0, width: 17.0, height: 13.0))
            clip.addClip()
        }
        NSColor.systemTeal.withAlphaComponent(action.toyOpacity).setFill()
        NSBezierPath(ovalIn: NSRect(x: p.x - 7, y: p.y - 10, width: 14, height: 20)).fill()
        NSColor.white.withAlphaComponent(0.7 * action.toyOpacity).setStroke()
        let quill = NSBezierPath()
        quill.move(to: NSPoint(x: p.x, y: p.y - 8))
        quill.line(to: NSPoint(x: p.x, y: p.y + 8))
        quill.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let action, action.acceptsMovement else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard action.area.contains(point) else { return }
        dragging = true
        onMove?(point)
    }

    override func mouseDragged(with event: NSEvent) {
        if dragging {
            onMove?(convert(event.locationInWindow, from: nil))
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragging = false
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: moveBy(dx: -18, dy: 0)
        case 124: moveBy(dx: 18, dy: 0)
        case 125: moveBy(dx: 0, dy: -18)
        case 126: moveBy(dx: 0, dy: 18)
        case 53: onEnd?()
        default: super.keyDown(with: event)
        }
    }

    func moveBy(dx: CGFloat, dy: CGFloat) {
        guard let action, action.acceptsMovement else { return }
        onMove?(CGPoint(x: action.target.x + dx, y: action.target.y + dy))
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .group }

    override func accessibilityLabel() -> String? {
        "逗猫棒，方向键移动，向下靠近，停住让猫抓住，Escape 结束"
    }

    override func accessibilityValue() -> Any? {
        guard let action else { return "玩耍已结束" }
        if action.succeeded { return "抓住啦" }
        if !action.acceptsMovement { return "正在收尾" }
        return action.canGrab ? "可抓取，停住试试" : "移动到猫爪附近"
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [
            NSAccessibilityCustomAction(name: "向左", handler: { [weak self] in self?.moveBy(dx: -18, dy: 0); return true }),
            NSAccessibilityCustomAction(name: "向右", handler: { [weak self] in self?.moveBy(dx: 18, dy: 0); return true }),
            NSAccessibilityCustomAction(name: "靠近", handler: { [weak self] in self?.moveBy(dx: 0, dy: -18); return true }),
            NSAccessibilityCustomAction(name: "移远", handler: { [weak self] in self?.moveBy(dx: 0, dy: 18); return true }),
            NSAccessibilityCustomAction(name: "结束玩耍", handler: { [weak self] in self?.onEnd?(); return true })
        ]
    }
}
