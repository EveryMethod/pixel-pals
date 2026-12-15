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
    private var leftPawOffset = CGPoint.zero
    private var rightPawOffset = CGPoint.zero
    private var lastAppliedState: PetAnimationState?
    private var lastBounceCount: Int = 0
    private var lastPetStrokeCount: Int = 0
    private var playbackActive: Bool = true
    private var pendingLook: DispatchWorkItem?
    private var attentionOrigin: CGPoint?
    private var actionStartedAt: CFTimeInterval = 0
    private var targetFrame: NSRect = .zero
    private var appliedWandLookX: Double = 0
    private var appliedWandLookY: Double = 0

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
        NSRect(x: (bounds.width - 144) / 2, y: 0, width: 144, height: 144)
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

    private func updateWandPaws(_ command: RenderCommand) {
        // Full-body wand_probe / wand_crouch / wand_pounce / wand_catch drawings now articulate
        // shoulder, elbow, wrist, and spread toes directly without rubber-band stretching the seated paw!
        if leftPawOffset != .zero {
            viewModel.numberInput(named: "leftPawX")?.setValue(0)
            viewModel.numberInput(named: "leftPawY")?.setValue(0)
            leftPawOffset = .zero
        }
        if rightPawOffset != .zero {
            viewModel.numberInput(named: "rightPawX")?.setValue(0)
            viewModel.numberInput(named: "rightPawY")?.setValue(0)
            rightPawOffset = .zero
        }
    }

    func apply(_ command: RenderCommand) {
        let styleChanged = command.canvasStyle != renderCommand.canvasStyle
        renderCommand = command
        if styleChanged {
            layoutRiveView(animated: true)
        }

        updateWandPaws(command)
        let state = command.animationState
        guard state != lastAppliedState else { return }

        viewModel.setInput(RiveContract.Input.action, value: Double(state.action.rawValue))
        viewModel.setInput(RiveContract.Input.posture, value: Double(state.posture.rawValue))
        viewModel.setInput(RiveContract.Input.mealPhase, value: Double(state.mealPhase.rawValue))
        viewModel.setInput(RiveContract.Input.wandPhase, value: Double(state.wandPhase.rawValue))
        viewModel.setInput(RiveContract.Input.invitePhase, value: Double(state.invitePhase.rawValue))
        viewModel.setInput(RiveContract.Input.mood, value: state.mood)
        // Keep the last portion visible while the cat withdraws from the bowl.
        if state.action == .feeding || state.mealPhase != .none {
            viewModel.setInput(RiveContract.Input.foodLevel, value: state.foodLevel)
        }
        viewModel.setInput(RiveContract.Input.isHovering, value: state.isHovering)
        viewModel.setInput(RiveContract.Input.isInviting, value: state.isInviting)
        viewModel.setInput(RiveContract.Input.isWandGrabbing, value: state.isWandGrabbing)

        if state.action != lastAppliedState?.action {
            actionStartedAt = CACurrentMediaTime()
            clearCursorAttention()
        }
        if let wx = state.wandLookX, let wy = state.wandLookY {
            let dx = wx - appliedWandLookX
            let dy = wy - appliedWandLookY
            let dist = hypot(dx, dy)
            let maxStep = 14.0
            if dist > maxStep && dist > 1e-6 {
                appliedWandLookX += dx * (maxStep / dist)
                appliedWandLookY += dy * (maxStep / dist)
            } else {
                appliedWandLookX = wx
                appliedWandLookY = wy
            }
            viewModel.setInput(RiveContract.Input.lookX, value: appliedWandLookX)
            viewModel.setInput(RiveContract.Input.lookY, value: appliedWandLookY)
        } else if appliedWandLookX != 0 || appliedWandLookY != 0 {
            appliedWandLookX = 0
            appliedWandLookY = 0
        }

        if state.bounceCount > lastBounceCount {
            viewModel.triggerInput(RiveContract.Input.tapBounce)
            lastBounceCount = state.bounceCount
        }
        if state.petStrokeCount > lastPetStrokeCount {
            viewModel.triggerInput(RiveContract.Input.petStroke)
            lastPetStrokeCount = state.petStrokeCount
        }

        if !playbackActive { viewModel.pause() }
        lastAppliedState = state
    }

    func setPlaybackActive(_ active: Bool) {
        let shouldPlay = active && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard shouldPlay != playbackActive else { return }
        playbackActive = shouldPlay
        if shouldPlay {
            viewModel.play()
        } else {
            clearCursorAttention()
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

        if renderCommand.animationState.posture == .loafed || renderCommand.animationState.action == .loaf {
            let bodyX = (nx - 0.50) / 0.36
            let bodyY = (ny - 0.30) / 0.22
            let headX = (nx - 0.50) / 0.25
            let headY = (ny - 0.49) / 0.23
            let onLoaf = bodyX*bodyX + bodyY*bodyY <= 1 || headX*headX + headY*headY <= 1
            if renderCommand.animationState.posture == .loafed || CACurrentMediaTime() - actionStartedAt >= 1 {
                return onLoaf
            }
            if onLoaf { return true }
        }

        if [.sideRestLeft, .sideRestRight, .curled].contains(renderCommand.animationState.posture)
            && (renderCommand.animationState.action == .petted
                || [.sideRestLeft, .sideRestRight, .rest].contains(renderCommand.animationState.action)) {
            let x = (nx - 0.50) / 0.44
            let y = (ny - 0.25) / 0.20
            if renderCommand.animationState.action == .petted || CACurrentMediaTime() - actionStartedAt > 1.4 {
                return x * x + y * y <= 1
            }
            if x * x + y * y <= 1 { return true }
        }
        switch renderCommand.animationState.action {
        case .stretch, .stretchRight:
            let x = (nx - 0.50) / 0.42
            let y = (ny - 0.28) / 0.21
            if CACurrentMediaTime() - actionStartedAt < 2.6 { return x*x + y*y <= 1 }
        case .loaf:
            let bodyX = (nx - 0.50) / 0.36
            let bodyY = (ny - 0.30) / 0.22
            let headX = (nx - 0.50) / 0.24
            let headY = (ny - 0.49) / 0.22
            let onLoaf = bodyX*bodyX + bodyY*bodyY <= 1 || headX*headX + headY*headY <= 1
            if CACurrentMediaTime() - actionStartedAt >= 1 { return onLoaf }
            if onLoaf { return true }
        case .stalk, .missedPounce:
            let x = (nx - 0.50) / 0.42
            let y = (ny - 0.30) / 0.23
            return x*x + y*y <= 1
        case .play where renderCommand.animationState.wandPhase != .none:
            let x = (nx - 0.50) / 0.42
            let y = (ny - 0.30) / 0.24
            return x*x + y*y <= 1
        case .invitation:
            let headX = (nx - 0.49) / 0.31
            let headY = (ny - 0.67) / 0.25
            let bodyX = (nx - 0.53) / 0.37
            let bodyY = (ny - 0.33) / 0.30
            return headX * headX + headY * headY <= 1 || bodyX * bodyX + bodyY * bodyY <= 1
        default: break
        }

        if renderCommand.animationState.action == .feeding && renderCommand.animationState.mealPhase != .leavingBowl {
            let headX = (nx - 0.36) / 0.25
            let headY = (ny - 0.50) / 0.27
            let bodyX = (nx - 0.63) / 0.28
            let bodyY = (ny - 0.36) / 0.26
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
                self?.updateCursorAttention(at: NSEvent.mouseLocation)
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.updateCursorAttention(at: NSEvent.mouseLocation)
            }
            return event
        }
    }

    private var allowsCursorAttention: Bool {
        if [.sideRestLeft, .sideRestRight, .curled].contains(renderCommand.animationState.posture) {
            return false
        }
        switch renderCommand.animationState.action {
        case .feeding, .rest, .washFace, .scratchEar, .knead, .stretch, .stretchRight,
             .sideRestLeft, .sideRestRight, .stalk, .missedPounce, .invitation: return false
        default: return renderCommand.animationState.wandLookX == nil
        }
    }

    private func clearCursorAttention() {
        pendingLook?.cancel()
        pendingLook = nil
        attentionOrigin = nil
        viewModel.numberInput(named: RiveContract.Input.earDirection)?.setValue(0)
        viewModel.setInput(RiveContract.Input.lookX, value: 0.0)
        viewModel.setInput(RiveContract.Input.lookY, value: 0.0)
    }

    func updateCursorAttention(at point: CGPoint) {
        guard playbackActive, allowsCursorAttention, let window, window.isVisible else { return }
        let dx = point.x - window.frame.midX
        let dy = window.frame.midY + 12 - point.y
        guard hypot(dx, dy) <= 280 else {
            if attentionOrigin != nil { clearCursorAttention() }
            return
        }
        if let origin = attentionOrigin, hypot(point.x - origin.x, point.y - origin.y) <= 6 { return }
        attentionOrigin = point
        pendingLook?.cancel()
        let ear = max(-100, min(100, Double(dx) * 2))
        viewModel.numberInput(named: RiveContract.Input.earDirection)?.setValue(Float(ear))
        let look = DispatchWorkItem { [weak self] in
            guard let self, self.attentionOrigin == point, self.playbackActive,
                  self.allowsCursorAttention, self.window?.isVisible == true else { return }
            self.viewModel.setInput(RiveContract.Input.lookX, value: max(-100, min(100, Double(dx) / 1.8)))
            self.viewModel.setInput(RiveContract.Input.lookY, value: max(-100, min(100, Double(dy) / 1.8)))
        }
        pendingLook = look
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: look)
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
