import AppKit
import MetalKit
import PixelPalsCore
import RiveRuntime

/// Common surface interface implemented by both the 60fps Rive vector view
/// and the legacy sprite-sheet `PetView` fallback.
@MainActor
protocol PetSurfaceView: NSView {
    var onMouseDownAt: ((CGPoint, Bool) -> Void)? { get set }
    var onMouseDraggedAt: ((CGPoint, Bool) -> Void)? { get set }
    var onMouseUpAt: ((CGPoint, Bool) -> Void)? { get set }
    var onAccessibilityPet: (() -> Void)? { get set }
    var onHoverChanged: ((Bool) -> Void)? { get set }

    func apply(_ command: RenderCommand)
    func setPlaybackActive(_ active: Bool)
}

/// 60fps Metal-backed Rive vector renderer for `assets/pet.riv`.
/// Maps semantic `PetAnimationState` from `PixelPalsCore` to `PetStateMachine` inputs
/// and streams real-time cursor position into the 2.5D `lookX` / `lookY` Joystick.
@MainActor
final class RivePetView: NSView, PetSurfaceView {
    private let viewModel: RiveViewModel
    private let riveView: RiveView
    private var hoverTracking: NSTrackingArea?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?

    var onMouseDownAt: ((CGPoint, Bool) -> Void)?
    var onMouseDraggedAt: ((CGPoint, Bool) -> Void)?
    var onMouseUpAt: ((CGPoint, Bool) -> Void)?
    var onAccessibilityPet: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private(set) var renderCommand: RenderCommand = RenderCommand(sheet: .idle, poseIndex: 0)
    private(set) var loadedSummary: String = ""
    private var lastAppliedState: PetAnimationState?
    private var lastBounceCount: Int = 0
    private var lastPetStrokeCount: Int = 0
    private var playbackActive: Bool = true
    private var targetFrame: NSRect = .zero

    /// Attempts to load `pet.riv` (preferring live `<repo>/assets/pet.riv`, then bundle) and bind `PetArtboard` / `PetStateMachine`.
    /// Returns `nil` when `pet.riv` is absent or invalid so the app falls back to legacy sprite sheets.
    convenience init?(frame: NSRect, bundle: Bundle = .main) {
        guard let url = AssetLocator.resolvePetRivURL(bundle: bundle) else {
            return nil
        }
        self.init(frame: frame, fileURL: url)
    }

    init?(frame: NSRect, fileURL: URL) {
        let model: RiveModel
        do {
            let data = try Data(contentsOf: fileURL)
            guard !data.isEmpty else { return nil }
            let riveFile = try RiveFile(data: data, loadCdn: false)
            model = RiveModel(riveFile: riveFile)
        } catch {
            NSLog("[PixelPals] Failed to load %@: %@", fileURL.path, error.localizedDescription)
            return nil
        }

        let allArtboards = model.riveFile.artboardNames()
        let artboardName: String? = allArtboards.contains(RiveContract.artboardName)
            ? RiveContract.artboardName
            : nil

        let resolvedArtboard: RiveArtboard?
        if let artboardName {
            resolvedArtboard = try? model.riveFile.artboard(fromName: artboardName)
        } else {
            resolvedArtboard = try? model.riveFile.artboard()
        }
        let smNames = resolvedArtboard?.stateMachineNames() ?? []
        let resolvedStateMachine: String?
        if smNames.contains(RiveContract.stateMachineName) {
            resolvedStateMachine = RiveContract.stateMachineName
        } else {
            resolvedStateMachine = smNames.first
        }

        let vm = RiveViewModel(
            model,
            stateMachineName: resolvedStateMachine,
            fit: .contain,
            alignment: .center,
            autoPlay: true,
            artboardName: artboardName
        )
        vm.setPreferredFramesPerSecond(preferredFramesPerSecond: 60)
        let abLabel = artboardName ?? (allArtboards.first ?? "默认画板")
        let smLabel = resolvedStateMachine ?? "默认时间轴"
        self.loadedSummary = "\(abLabel) · \(smLabel)"

        let rv = vm.createRiveView()
        rv.drawOptimization = .drawOnChanged
        rv.wantsLayer = true
        rv.layer?.isOpaque = false
        rv.layer?.backgroundColor = NSColor.clear.cgColor
        if let mtkLayer = rv.layer as? CAMetalLayer {
            mtkLayer.isOpaque = false
        }
        rv.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        self.viewModel = vm
        self.riveView = rv
        super.init(frame: frame)

        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor

        addSubview(riveView)
        layoutRiveView()
        installMouseLookMonitors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
        }
    }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Capture pointer events on this container so gesture tracking matches PetView cleanly.
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func layout() {
        super.layout()
        layoutRiveView()
    }

    private var drawingRect: NSRect {
        if renderCommand.canvasStyle == .invitation {
            return NSRect(x: (bounds.width - 180) / 2, y: -9, width: 180, height: 180)
        }
        return NSRect(x: (bounds.width - 144) / 2, y: 0, width: 144, height: 144)
    }

    private func layoutRiveView(animated: Bool = false) {
        let dest = drawingRect
        guard dest != targetFrame else { return }
        targetFrame = dest
        let layer = riveView.layer
        let previous = layer?.presentation()?.frame ?? riveView.frame
        riveView.frame = dest
        layer?.removeAnimation(forKey: "invitationSize")
        guard animated, playbackActive, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let layer, previous.width > 0 else { return }

        // Keep the Metal drawable at its final resolution while the layer eases into place.
        var from = CATransform3DMakeScale(previous.width / dest.width, previous.height / dest.height, 1)
        from.m41 = previous.minX - dest.minX + layer.anchorPoint.x * (previous.width - dest.width)
        from.m42 = previous.minY - dest.minY + layer.anchorPoint.y * (previous.height - dest.height)
        let resize = CABasicAnimation(keyPath: "transform")
        resize.fromValue = NSValue(caTransform3D: from)
        resize.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        resize.duration = 0.24
        resize.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(resize, forKey: "invitationSize")
    }

    func apply(_ command: RenderCommand) {
        let styleChanged = command.canvasStyle != renderCommand.canvasStyle
        renderCommand = command
        if styleChanged {
            layoutRiveView(animated: true)
        }

        let state = command.animationState
        guard state != lastAppliedState else { return }

        viewModel.setInput(RiveContract.Input.action, value: Double(state.action.rawValue))
        viewModel.setInput(RiveContract.Input.mood, value: state.mood)
        viewModel.setInput(RiveContract.Input.foodLevel, value: state.foodLevel)
        viewModel.setInput(RiveContract.Input.isHovering, value: state.isHovering)
        viewModel.setInput(RiveContract.Input.isInviting, value: state.isInviting)
        viewModel.setInput(RiveContract.Input.isWandGrabbing, value: state.isWandGrabbing)

        if let wx = state.wandLookX, let wy = state.wandLookY {
            viewModel.setInput(RiveContract.Input.lookX, value: wx)
            viewModel.setInput(RiveContract.Input.lookY, value: wy)
        } else if state.action == .feeding || state.action == .rest {
            viewModel.setInput(RiveContract.Input.lookX, value: Double(0))
            viewModel.setInput(RiveContract.Input.lookY, value: Double(0))
        }

        if state.bounceCount > lastBounceCount {
            viewModel.triggerInput(RiveContract.Input.tapBounce)
            lastBounceCount = state.bounceCount
        }
        if state.petStrokeCount > lastPetStrokeCount {
            viewModel.triggerInput(RiveContract.Input.petStroke)
            lastPetStrokeCount = state.petStrokeCount
        }

        lastAppliedState = state
    }

    func setPlaybackActive(_ active: Bool) {
        let shouldPlay = active && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard shouldPlay != playbackActive else { return }
        playbackActive = shouldPlay
        if shouldPlay {
            viewModel.play()
        } else {
            viewModel.pause()
        }
    }

    func triggerPreviewBounce() {
        viewModel.triggerInput(RiveContract.Input.tapBounce)
    }

    func triggerPreviewPetStroke() {
        viewModel.triggerInput(RiveContract.Input.petStroke)
    }

    /// Elliptical seated-cat silhouette hit test inside `drawingRect` so transparent margins stay unclickable.
    func isOnCat(_ point: NSPoint) -> Bool {
        let rect = riveView.layer?.presentation()?.frame ?? riveView.frame
        guard bounds.contains(point), rect.contains(point) else { return false }
        let nx = (point.x - rect.minX) / rect.width
        let ny = (point.y - rect.minY) / rect.height

        if renderCommand.animationState.action == .feeding {
            let headX = (nx - 0.33) / 0.22
            let headY = (ny - 0.40) / 0.23
            let bodyX = (nx - 0.65) / 0.26
            let bodyY = (ny - 0.29) / 0.20
            return headX * headX + headY * headY <= 1 || bodyX * bodyX + bodyY * bodyY <= 1
        }

        // Head circle + seated body oval matching the 512x512 British Shorthair silhouette.
        let headDx = (nx - 0.50) / 0.31
        let headDy = (ny - 0.67) / 0.25
        let inHead = (headDx * headDx + headDy * headDy) <= 1.0

        let bodyDx = (nx - 0.52) / 0.36
        let bodyDy = (ny - 0.32) / 0.30
        let inBody = (bodyDx * bodyDx + bodyDy * bodyDy) <= 1.0

        return inHead || inBody
    }

    private func installMouseLookMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateLookFromCurrentMouseLocation()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.updateLookFromCurrentMouseLocation()
            }
            return event
        }
    }

    private func updateLookFromCurrentMouseLocation() {
        guard playbackActive, let window, window.isVisible else { return }
        // While wand play is active, wand coordinates own lookX/lookY; during feeding/sleeping, keep gaze focused.
        let action = renderCommand.animationState.action
        if renderCommand.animationState.wandLookX != nil || action == .feeding || action == .rest { return }

        let screenPt = NSEvent.mouseLocation
        let winCenter = NSPoint(x: window.frame.midX, y: window.frame.midY + 12)
        let radius: CGFloat = 280
        let lx = max(-100.0, min(100.0, Double((screenPt.x - winCenter.x) / radius) * 100.0))
        // AppKit screen Y increases upward; Rive lookY is -100 (up) to +100 (down).
        let ly = max(-100.0, min(100.0, Double((winCenter.y - screenPt.y) / radius) * 100.0))
        viewModel.setInput(RiveContract.Input.lookX, value: lx)
        viewModel.setInput(RiveContract.Input.lookY, value: ly)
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
