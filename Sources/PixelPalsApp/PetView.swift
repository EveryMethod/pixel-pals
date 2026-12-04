import AppKit
import PixelPalsCore

final class PetPanel: NSPanel {
    var allowsPlayFocus = false
    override var canBecomeKey: Bool { allowsPlayFocus }
}

final class PetView: NSView, PetSurfaceView {
    private let manifest: SequenceManifest
    private let atlasManager: AtlasCacheManager
    private let atlasLoader: AppKitAtlasLoader
    private var hoverTracking: NSTrackingArea?

    var onMouseDownAt: ((CGPoint, Bool) -> Void)?
    var onMouseDraggedAt: ((CGPoint, Bool) -> Void)?
    var onMouseUpAt: ((CGPoint, Bool) -> Void)?
    var onAccessibilityPet: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private(set) var renderCommand: RenderCommand = RenderCommand(sheet: .idle, poseIndex: 0)

    init(
        frame: NSRect,
        manifest: SequenceManifest,
        atlasManager: AtlasCacheManager,
        atlasLoader: AppKitAtlasLoader
    ) {
        self.manifest = manifest
        self.atlasManager = atlasManager
        self.atlasLoader = atlasLoader
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(_ command: RenderCommand) {
        guard command != renderCommand else { return }
        renderCommand = command
        needsDisplay = true
    }

    func setPlaybackActive(_ active: Bool) {}

    private var drawingRect: NSRect {
        if renderCommand.canvasStyle == .invitation {
            return NSRect(x: (bounds.width - 180) / 2, y: -9, width: 180, height: 180)
        }
        return NSRect(x: (bounds.width - 144) / 2, y: 0, width: 144, height: 144)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cgContext = NSGraphicsContext.current?.cgContext,
              let image = atlasLoader.frameImage(for: renderCommand, manifest: manifest, atlasManager: atlasManager) else {
            return
        }
        cgContext.saveGState()
        cgContext.interpolationQuality = .high
        let dest = drawingRect.offsetBy(dx: 0, dy: renderCommand.bounceOffset)
        cgContext.draw(image, in: dest)
        cgContext.restoreGState()
    }

    func isOnCat(_ point: NSPoint) -> Bool {
        let adjusted = NSPoint(x: point.x, y: point.y - renderCommand.bounceOffset)
        let rect = drawingRect
        guard bounds.contains(adjusted), rect.contains(adjusted) else { return false }
        let normX = (adjusted.x - rect.minX) / rect.width
        let normY = (adjusted.y - rect.minY) / rect.height
        let alpha = atlasLoader.alphaAt(
            normalizedX: normX,
            normalizedYFromBottom: normY,
            command: renderCommand,
            manifest: manifest,
            atlasManager: atlasManager
        )
        return alpha > 0.15
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        onMouseDownAt?(point, isOnCat(point))
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        onMouseDraggedAt?(point, isOnCat(point))
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        onMouseUpAt?(point, isOnCat(point))
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .button }

    override func accessibilityLabel() -> String? {
        renderCommand.acceptsInvitationResponse ? "猫咪，长按或轻抚回应亲近邀请" : "长按或轻抚，摸摸猫咪"
    }

    override func accessibilityPerformPress() -> Bool {
        onAccessibilityPet?()
        return true
    }
}
