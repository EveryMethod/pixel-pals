import AppKit

// ponytail: one local toy, with fixed pose tracks rather than a general animation engine.
struct WandAction {
    enum Phase { case playing, grabbing, satisfied, returning, finished }
    private(set) var phase: Phase = .playing
    private(set) var target = NSPoint(x: 145, y: 112)
    private(set) var succeeded = false
    private(set) var side = 1
    private(set) var reach: Double = 0
    private var duration: Double = 0
    private var phaseTime: Double = 0
    private var dwell: Double = 0
    private var dwellOrigin = NSPoint(x: 145, y: 112)
    private var moved = false
    private var returnPose = 0
    private var returnTarget = NSPoint.zero
    private var returnTime: Double = 0
    private(set) var gaze: Double = 0
    static let area = NSRect(x: 18, y: 8, width: 144, height: 112)
    static let dwellTime = 0.8
    var isFinished: Bool { phase == .finished }
    var acceptsMovement: Bool { phase == .playing }
    var canGrab: Bool {
        moved && (8...32).contains(target.y) &&
            ((30...72).contains(target.x) || (108...150).contains(target.x))
    }
    var displayTarget: NSPoint {
        let held = NSPoint(x: side < 0 ? 64 : 111, y: side < 0 ? 46 : 18)
        switch phase {
        case .grabbing:
            let progress = min(1, max(0, (phaseTime - 0.25) / 0.45))
            return NSPoint(x: target.x + (held.x - target.x) * progress,
                           y: target.y + (held.y - target.y) * progress)
        case .satisfied: return held
        case .returning: return returnTarget
        default: return target
        }
    }
    var toyOpacity: Double { phase == .returning ? max(0, 1 - returnTime / 0.3) : 1 }
    var pose: Int? {
        switch phase {
        case .playing:
            return reach > 0 ? (side < 0 ? 0 : 6) + min(5, Int(reach)) : nil
        case .grabbing: return (side < 0 ? 12 : 18) + min(5, Int(phaseTime / 0.14))
        case .satisfied: return side < 0 ? 17 : 23
        case .returning:
            return returnPose == (side < 0 ? 0 : 6) && gaze != 0 ? nil : returnPose
        case .finished: return nil
        }
    }

    mutating func move(to point: NSPoint) {
        guard acceptsMovement, point.x.isFinite, point.y.isFinite else { return }
        let next = NSPoint(x: min(Self.area.maxX, max(Self.area.minX, point.x)),
                           y: min(Self.area.maxY, max(Self.area.minY, point.y)))
        if next != target { moved = true }
        if hypot(next.x - dwellOrigin.x, next.y - dwellOrigin.y) > 4 {
            dwell = 0
            dwellOrigin = next
        }
        if (next.x < 90) != (target.x < 90) { dwell = 0 }
        target = next
        if !canGrab { dwell = 0 }
    }

    mutating func cancel() {
        guard phase != .returning, phase != .finished else { return }
        returnPose = pose ?? (side < 0 ? 0 : 6)
        returnTarget = displayTarget
        phase = .returning
        phaseTime = 0
    }

    mutating func advance(_ seconds: Double) {
        guard seconds.isFinite, seconds > 0 else { return }
        // Bound the substeps to the maximum life of one interaction, even after a stalled run loop.
        var remaining = min(seconds, 40)
        while remaining > 0 && !isFinished {
            let dt = min(remaining, 1.0 / 120)
            remaining -= dt
            phaseTime += dt
            switch phase {
            case .playing:
                duration += dt
                let desiredSide = target.x < 90 ? -1 : 1
                if reach == 0 { side = desiredSide }
                let wantsReach = moved && target.y < 60 && desiredSide == side
                let gazeGoal = wantsReach || reach > 0 ? 0 : Double(desiredSide * 12)
                gaze += min(abs(gazeGoal - gaze), dt * 30) * (gazeGoal >= gaze ? 1 : -1)
                reach = min(5, max(0, reach + (wantsReach && gaze == 0 ? dt : -dt) * 10))
                if canGrab && side == desiredSide { dwell += dt } else { dwell = 0 }
                if dwell >= Self.dwellTime && reach >= 5 {
                    phase = .grabbing; phaseTime = 0
                } else if duration >= 30 { cancel() }
            case .grabbing:
                if phaseTime >= 0.84 { succeeded = true; phase = .satisfied; phaseTime = 0 }
            case .satisfied:
                if phaseTime >= 0.7 { cancel() }
            case .returning:
                returnTime += dt
                gaze += min(abs(gaze), dt * 30) * (gaze <= 0 ? 1 : -1)
                if phaseTime >= 0.10 {
                    phaseTime -= 0.10
                    let base = side < 0 ? 0 : 6
                    let grabBase = side < 0 ? 12 : 18
                    if returnPose >= grabBase { returnPose = returnPose == grabBase ? base + 5 : returnPose - 1 }
                    else if returnPose > base { returnPose -= 1 }
                    else if gaze == 0 { phase = .finished }
                }
            case .finished: break
            }
        }
    }
}

let wandBitmap: NSBitmapImageRep? = {
    guard let url = Bundle.main.url(forResource: "play", withExtension: "png"),
          let data = try? Data(contentsOf: url), let bitmap = NSBitmapImageRep(data: data),
          bitmap.pixelsWide == 1536, bitmap.pixelsHigh == 1024, bitmap.hasAlpha,
          (bitmap.colorAt(x: 0, y: 0)?.alphaComponent ?? 1) < 0.1 else { return nil }
    return bitmap
}()
let wandSheet: NSImage? = {
    guard let bitmap = wandBitmap else { return nil }
    let image = NSImage(size: NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
    image.addRepresentation(bitmap)
    return image
}()

final class PetPanel: NSPanel {
    var allowsPlayFocus = false
    override var canBecomeKey: Bool { allowsPlayFocus }
}

final class WandView: NSView {
    var action: WandAction? { didSet { needsDisplay = true } }
    var onMove: ((NSPoint) -> Void)?
    var onEnd: (() -> Void)?
    private var dragging = false
    override var acceptsFirstResponder: Bool { true }
    override var needsPanelToBecomeKey: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let action else { return }
        if action.acceptsMovement {
            NSColor.controlAccentColor.withAlphaComponent(0.13).setFill()
            for x in [30.0, 108.0] {
                NSBezierPath(roundedRect: NSRect(x: x, y: 8, width: 42, height: 24), xRadius: 10, yRadius: 10).fill()
            }
        }
        let p = action.displayTarget
        if !action.succeeded {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 172, y: 138)); line.line(to: p)
            NSColor.systemBrown.withAlphaComponent(0.8 * action.toyOpacity).setStroke()
            line.lineWidth = 1.5; line.stroke()
        }
        NSColor.systemTeal.withAlphaComponent(action.toyOpacity).setFill()
        NSBezierPath(ovalIn: NSRect(x: p.x - 7, y: p.y - 10, width: 14, height: 20)).fill()
        NSColor.white.withAlphaComponent(0.7 * action.toyOpacity).setStroke()
        let quill = NSBezierPath(); quill.move(to: NSPoint(x: p.x, y: p.y - 8))
        quill.line(to: NSPoint(x: p.x, y: p.y + 8)); quill.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard action?.acceptsMovement == true else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard WandAction.area.contains(point) else { return }
        dragging = true
        onMove?(point)
    }
    override func mouseDragged(with event: NSEvent) {
        if dragging { onMove?(convert(event.locationInWindow, from: nil)) }
    }
    override func mouseUp(with event: NSEvent) { dragging = false }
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
        onMove?(NSPoint(x: action.target.x + dx, y: action.target.y + dy))
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "逗猫棒，方向键移动，向下靠近，停住让猫抓住，Escape 结束" }
    override func accessibilityValue() -> Any? {
        guard let action else { return "玩耍已结束" }
        if action.succeeded { return "抓住啦" }
        if !action.acceptsMovement { return "正在收尾" }
        return action.canGrab ? "可抓取，停住试试" : "移动到猫爪附近"
    }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [NSAccessibilityCustomAction(name: "向左", handler: { [weak self] in self?.moveBy(dx: -18, dy: 0); return true }),
         NSAccessibilityCustomAction(name: "向右", handler: { [weak self] in self?.moveBy(dx: 18, dy: 0); return true }),
         NSAccessibilityCustomAction(name: "靠近", handler: { [weak self] in self?.moveBy(dx: 0, dy: -18); return true }),
         NSAccessibilityCustomAction(name: "移远", handler: { [weak self] in self?.moveBy(dx: 0, dy: 18); return true }),
         NSAccessibilityCustomAction(name: "结束玩耍", handler: { [weak self] in self?.onEnd?(); return true })]
    }
}
