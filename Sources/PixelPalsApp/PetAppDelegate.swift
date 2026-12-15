import AppKit
import PixelPalsCore

@MainActor
final class PetAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let panel = PetPanel(
        contentRect: NSRect(x: 0, y: 0, width: 180, height: 156),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    private let feedingPanel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 194, height: 40),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    private let bubble = PetBubbleView()
    private let wandView = WandView(frame: NSRect(x: 0, y: 0, width: 180, height: 144))

    private let clock: SystemMonotonicClock
    private let manifest: SequenceManifest
    private let atlasLoader: AppKitAtlasLoader
    private let atlasManager: AtlasCacheManager
    private let coordinator: PetBehaviorCoordinator
    private var petView: any PetSurfaceView
    private var usingRiveRenderer: Bool
    private var lastRivSignature: String?
    private var lastRenderCommand: RenderCommand = RenderCommand(sheet: .idle, poseIndex: 0)
    private var previewOverrideAction: SemanticPetAction?
    private var previewFoodLevel: Double = 100

    private var statusItem: NSStatusItem!
    private var relationshipItem: NSMenuItem!
    private var todayItem: NSMenuItem!
    private var rendererItem: NSMenuItem!
    private var rivePreviewMenuItems: [NSMenuItem] = []
    private var feedingItem: NSMenuItem!
    private var playItem: NSMenuItem!
    private var playHelpItem: NSMenuItem!
    private var promptItem: NSMenuItem!
    private var invitationItem: NSMenuItem!
    private var invitationPromptItem: NSMenuItem!
    private var visibilityItem: NSMenuItem!

    private var timer: Timer?
    private var riveWatchTimer: Timer?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var hoveringPet = false
    private var hoveringBubble = false
    private var wasPlayFocused = false

    override init() {
        let clock = SystemMonotonicClock()
        self.clock = clock

        let loadedManifest: SequenceManifest
        if let manifestURL = AssetLocator.url(forResource: "sequences", withExtension: "json") {
            loadedManifest = SequenceManifest.load(from: manifestURL)
        } else {
            loadedManifest = SequenceManifest.failed("缺少动画序列清单 sequences.json")
        }
        self.manifest = loadedManifest

        let loader = AppKitAtlasLoader(resourceBundle: .main)
        self.atlasLoader = loader
        let atlasManager = AtlasCacheManager(
            manifest: loadedManifest,
            backend: loader,
            clock: clock,
            idleEvictionSeconds: 30
        )
        self.atlasManager = atlasManager

        let relationship = PetRelationship(
            defaults: .standard,
            calendar: .autoupdatingCurrent,
            now: Date.init,
            elapsed: { clock.now() }
        )
        let surfaceFrame = NSRect(x: 0, y: 0, width: 180, height: 156)
        let initialRivURL = AssetLocator.resolvePetRivURL()
        self.lastRivSignature = Self.rivFileSignature(for: initialRivURL)
        if let initialRivURL, let riveView = RivePetView(frame: surfaceFrame, fileURL: initialRivURL) {
            self.petView = riveView
            self.usingRiveRenderer = true
        } else {
            self.petView = PetView(
                frame: surfaceFrame,
                manifest: loadedManifest,
                atlasManager: atlasManager,
                atlasLoader: loader
            )
            self.usingRiveRenderer = false
        }
        self.coordinator = PetBehaviorCoordinator(
            relationship: relationship,
            atlasManager: atlasManager,
            manifest: loadedManifest,
            usesSpriteSheets: !usingRiveRenderer,
            monotonicClock: clock,
            reduceMotion: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        )
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        configurePanelsAndViews()
        configureStatusMenu()
        configureSystemObservers()
        configureMemoryPressureHandler()

        placeAtScreenEdge()
        panel.orderFrontRegardless()

        let initialStep = coordinator.currentStep(forcePublish: true)
        apply(initialStep)
        syncRendererPlayback()
        syncRiveHotReloadWatcher()
    }

    private func configurePanelsAndViews() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.title = "Pixel Pals"
        panel.contentView?.addSubview(petView)
        petView.setAccessibilityElement(true)

        feedingPanel.isOpaque = false
        feedingPanel.backgroundColor = .clear
        feedingPanel.hasShadow = true
        feedingPanel.level = .floating
        feedingPanel.collectionBehavior = panel.collectionBehavior
        feedingPanel.contentView = bubble
        feedingPanel.title = "猫咪互动"

        bubble.feedingButton.target = self
        bubble.feedingButton.action = #selector(requestFeeding)
        bubble.playButton.target = self
        bubble.playButton.action = #selector(requestPlay)
        bubble.onHoverChanged = { [weak self] hovering in
            guard let self else { return }
            self.hoveringBubble = hovering
            self.syncHoverState()
        }

        wandView.isHidden = true
        wandView.setAccessibilityElement(true)
        panel.contentView?.addSubview(wandView)
        wandView.onMove = { [weak self] point in
            guard let self else { return }
            self.apply(self.coordinator.moveWand(to: point))
        }
        wandView.onEnd = { [weak self] in
            self?.endPlay()
        }

        bindSurfaceCallbacks(petView)
    }

    private func bindSurfaceCallbacks(_ surface: any PetSurfaceView) {
        surface.onHoverChanged = { [weak self] hovering in
            guard let self else { return }
            self.hoveringPet = hovering
            self.syncHoverState()
        }
        surface.onMouseDownAt = { [weak self] point, isOnCat in
            guard let self else { return }
            self.apply(self.coordinator.handleMouseDown(at: point, isOnCat: isOnCat))
        }
        surface.onMouseDraggedAt = { [weak self] point, isOnCat in
            guard let self else { return }
            if self.coordinator.windowDragAnchor == nil {
                self.apply(self.coordinator.handleMouseDragged(to: point, isOnCat: isOnCat))
            }
            if let anchor = self.coordinator.windowDragAnchor {
                self.movePet(to: point, holding: anchor)
            }
        }
        surface.onMouseUpAt = { [weak self] point, isOnCat in
            guard let self else { return }
            if let anchor = self.coordinator.windowDragAnchor {
                self.movePet(to: point, holding: anchor)
                self.keepPetOnScreen()
            }
            self.apply(self.coordinator.handleMouseUp(at: point, isOnCat: isOnCat))
        }
        surface.onAccessibilityPet = { [weak self] in
            guard let self else { return }
            self.apply(self.coordinator.handlePet())
        }
    }

    private func configureStatusMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.title = "✿"
        statusItem.button?.toolTip = "Pixel Pal"

        let menu = NSMenu()
        menu.autoenablesItems = false
        relationshipItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        relationshipItem.isEnabled = false
        menu.addItem(relationshipItem)

        todayItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        todayItem.isEnabled = false
        menu.addItem(todayItem)

        rendererItem = NSMenuItem(
            title: makeRendererStatusTitle(),
            action: nil,
            keyEquivalent: ""
        )
        rendererItem.isEnabled = false
        menu.addItem(rendererItem)

        let debugRoot = NSMenuItem(title: "Rive 调试与热重载", action: nil, keyEquivalent: "")
        debugRoot.submenu = buildRiveDebugMenu()
        menu.addItem(debugRoot)

        menu.addItem(.separator())

        feedingItem = NSMenuItem(title: "喂食", action: #selector(requestFeeding), keyEquivalent: "")
        feedingItem.target = self
        menu.addItem(feedingItem)

        playItem = NSMenuItem(title: "玩一会儿", action: #selector(requestPlay), keyEquivalent: "")
        playItem.target = self
        menu.addItem(playItem)

        playHelpItem = NSMenuItem(title: "怎么玩逗猫棒", action: #selector(showPlayHelp), keyEquivalent: "")
        playHelpItem.target = self
        menu.addItem(playHelpItem)

        promptItem = NSMenuItem(title: "主动讨食提示", action: #selector(toggleFeedingPrompts), keyEquivalent: "")
        promptItem.target = self
        menu.addItem(promptItem)

        invitationItem = NSMenuItem(title: "回应亲近邀请", action: #selector(respondToInvitation), keyEquivalent: "")
        invitationItem.target = self
        menu.addItem(invitationItem)

        invitationPromptItem = NSMenuItem(title: "主动亲近邀请", action: #selector(toggleInvitations), keyEquivalent: "")
        invitationPromptItem.target = self
        menu.addItem(invitationPromptItem)

        menu.addItem(.separator())

        visibilityItem = NSMenuItem(title: "隐藏猫咪", action: #selector(toggleVisibility), keyEquivalent: "")
        visibilityItem.target = self
        menu.addItem(visibilityItem)

        let quitItem = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        menu.delegate = self
        statusItem.menu = menu
    }

    private func configureSystemObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspaceCenter.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        workspaceCenter.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspaceCenter.addObserver(self, selector: #selector(didWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspaceCenter.addObserver(
            self,
            selector: #selector(accessibilityOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    private func configureMemoryPressureHandler() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.apply(self.coordinator.handleMemoryPressure())
        }
        source.resume()
        memoryPressureSource = source
    }

    // MARK: - NSMenuDelegate (On-Demand Menu Refresh Only!)

    func menuWillOpen(_ menu: NSMenu) {
        let state = coordinator.makeMenuState()
        relationshipItem.title = state.relationshipTitle
        todayItem.title = state.todayTitle
        rendererItem.title = makeRendererStatusTitle()
        feedingItem.title = state.feedingTitle
        feedingItem.isEnabled = state.feedingEnabled
        playItem.title = state.playTitle
        playItem.isEnabled = state.playEnabled
        playHelpItem.isEnabled = state.playHelpEnabled
        promptItem.state = state.feedingPromptsEnabled ? .on : .off
        invitationItem.isEnabled = state.invitationEnabled
        invitationPromptItem.state = state.invitationsEnabled ? .on : .off
        visibilityItem.title = state.visibilityTitle
        refreshRiveDebugMenuStates()
    }

    // MARK: - Actions

    private func syncHoverState() {
        let isHovering = hoveringPet || hoveringBubble
        if isHovering != coordinator.isHovering {
            apply(coordinator.handleHoverChanged(isHovering: isHovering))
        }
    }

    @objc private func requestFeeding() {
        apply(coordinator.requestFeeding())
    }

    @objc private func requestPlay() {
        apply(coordinator.requestPlay())
    }

    @objc private func endPlay() {
        apply(coordinator.endPlay())
    }

    @objc private func showPlayHelp() {
        apply(coordinator.showPlayHelp())
    }

    @objc private func respondToInvitation() {
        apply(coordinator.respondToInvitation())
    }

    @objc private func toggleFeedingPrompts() {
        apply(coordinator.toggleFeedingPrompts())
    }

    @objc private func toggleInvitations() {
        apply(coordinator.toggleInvitations())
    }

    @objc private func toggleVisibility() {
        let step = coordinator.toggleVisibility()
        if coordinator.isVisible {
            keepPetOnScreen()
            panel.orderFrontRegardless()
        } else {
            hoveringPet = false
            hoveringBubble = false
            panel.orderOut(nil)
            feedingPanel.orderOut(nil)
        }
        apply(step)
        syncRendererPlayback()
        syncRiveHotReloadWatcher()
    }

    @objc private func willSleep() {
        hoveringPet = false
        hoveringBubble = false
        feedingPanel.orderOut(nil)
        apply(coordinator.handleWillSleep())
        syncRendererPlayback()
        syncRiveHotReloadWatcher()
    }

    @objc private func didWake() {
        apply(coordinator.handleDidWake())
        syncRendererPlayback()
        syncRiveHotReloadWatcher()
    }

    @objc private func screenChanged() {
        let step = coordinator.handleScreenChanged()
        keepPetOnScreen()
        apply(step)
    }

    @objc private func accessibilityOptionsChanged() {
        apply(coordinator.tick())
        syncRendererPlayback()
    }

    private func syncRendererPlayback() {
        petView.setPlaybackActive(coordinator.isVisible && !coordinator.isSleeping)
    }

    @objc private func quit() {
        timer?.invalidate()
        timer = nil
        riveWatchTimer?.invalidate()
        riveWatchTimer = nil
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        _ = coordinator.endPlay()
        NSApp.terminate(nil)
    }

    // MARK: - Rive Live Hot-Reload & State Machine Preview

    private static func rivFileSignature(for url: URL?) -> String? {
        guard let url,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber,
              size.int64Value > 0 else {
            return nil
        }
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(size.int64Value)|\(mtime)"
    }

    private func makeRendererStatusTitle() -> String {
        if usingRiveRenderer, let riveSurface = petView as? RivePetView {
            let suffix = previewOverrideAction != nil ? " [预览锁定]" : ""
            return "渲染引擎：Rive 60fps（\(riveSurface.loadedSummary)）\(suffix)"
        }
        return "渲染引擎：传统序列帧（导出 assets/pet.riv 自动热切换）"
    }

    private func syncRiveHotReloadWatcher() {
        riveWatchTimer?.invalidate()
        riveWatchTimer = nil
        guard AssetLocator.workspaceAssetsDirectory != nil,
              coordinator.isVisible,
              !coordinator.isSleeping else {
            return
        }
        let watch = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reloadRiveSurfaceIfChanged(force: false)
            }
        }
        watch.tolerance = 0.25
        RunLoop.main.add(watch, forMode: .common)
        riveWatchTimer = watch
    }

    private func reloadRiveSurfaceIfChanged(force: Bool) {
        let resolvedURL = AssetLocator.resolvePetRivURL()
        let sig = Self.rivFileSignature(for: resolvedURL)
        if !force && sig == lastRivSignature {
            return
        }
        lastRivSignature = sig

        let surfaceFrame = NSRect(x: 0, y: 0, width: 180, height: 156)
        let replacement: any PetSurfaceView
        if let resolvedURL, let riveView = RivePetView(frame: surfaceFrame, fileURL: resolvedURL) {
            replacement = riveView
            usingRiveRenderer = true
            NSLog("[PixelPals] Hot-reloaded pet.riv (%@)", riveView.loadedSummary)
        } else {
            replacement = PetView(
                frame: surfaceFrame,
                manifest: manifest,
                atlasManager: atlasManager,
                atlasLoader: atlasLoader
            )
            usingRiveRenderer = false
        }

        coordinator.setUsesSpriteSheets(!usingRiveRenderer)
        let oldView = petView
        coordinator.cancelGesture()
        petView = replacement
        bindSurfaceCallbacks(replacement)
        replacement.setAccessibilityElement(!wasPlayFocused)

        if let contentView = panel.contentView {
            contentView.addSubview(replacement, positioned: .below, relativeTo: wandView)
        }
        oldView.removeFromSuperview()

        rendererItem?.title = makeRendererStatusTitle()
        apply(coordinator.currentStep(forcePublish: true))
        syncRendererPlayback()
    }

    private func buildRiveDebugMenu() -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false
        rivePreviewMenuItems.removeAll()

        let reloadItem = NSMenuItem(title: "立即重载 assets/pet.riv", action: #selector(forceReloadRiv), keyEquivalent: "r")
        reloadItem.target = self
        sub.addItem(reloadItem)

        let bounceItem = NSMenuItem(title: "触发 tapBounce（轻触 Q 弹）", action: #selector(firePreviewBounce), keyEquivalent: "")
        bounceItem.target = self
        sub.addItem(bounceItem)

        let strokeItem = NSMenuItem(title: "触发 petStroke（抚摸微反馈）", action: #selector(firePreviewStroke), keyEquivalent: "")
        strokeItem.target = self
        sub.addItem(strokeItem)

        sub.addItem(.separator())

        let autoItem = NSMenuItem(title: "跟随自然行为（默认）", action: #selector(selectPreviewAction(_:)), keyEquivalent: "")
        autoItem.target = self
        autoItem.tag = -1
        sub.addItem(autoItem)
        rivePreviewMenuItems.append(autoItem)

        sub.addItem(.separator())

        let presets: [(Int, String)] = [
            (SemanticPetAction.idle.rawValue, "0 · Idle（默认待机）"),
            (SemanticPetAction.petted.rawValue, "1 · Petted（被抚摸眯笑）"),
            (SemanticPetAction.nuzzle.rawValue, "2 · Nuzzle（主动蹭脸）"),
            (SemanticPetAction.lick.rawValue, "3 · Lick（舔爪）"),
            (SemanticPetAction.feeding.rawValue, "4 · Feeding（进食 · 满碗 100）"),
            (104, "4 · Feeding（进食 · 半碗 40）"),
            (SemanticPetAction.expecting.rawValue, "5 · Expecting（期待讨食）"),
            (SemanticPetAction.play.rawValue, "6 · Play（逗猫棒互动）"),
            (SemanticPetAction.drowsy.rawValue, "7 · Drowsy（犯困打盹）"),
            (SemanticPetAction.rest.rawValue, "8 · Rest（蜷缩安睡）"),
            (SemanticPetAction.yawn.rawValue, "9 · Yawn（打哈欠）"),
            (SemanticPetAction.stretch.rawValue, "10 · Stretch（伸懒腰）"),
            (SemanticPetAction.invitation.rawValue, "12 · Invitation（亲近邀请）"),
            (SemanticPetAction.tail.rawValue, "13 · Tail（悠闲摇尾）"),
            (SemanticPetAction.loaf.rawValue, "揣爪趴卧"),
            (SemanticPetAction.washFace.rawValue, "舔爪洗脸"),
            (SemanticPetAction.scratchEar.rawValue, "挠耳甩头"),
            (SemanticPetAction.knead.rawValue, "交替踩奶"),
            (SemanticPetAction.stalk.rawValue, "伏低盯梢"),
            (SemanticPetAction.missedPounce.rawValue, "扑空寻找"),
            (SemanticPetAction.sideRestLeft.rawValue, "转身侧卧 · 朝左"),
            (SemanticPetAction.sideRestRight.rawValue, "转身侧卧 · 朝右")
        ]
        for (tag, title) in presets {
            let item = NSMenuItem(title: title, action: #selector(selectPreviewAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            sub.addItem(item)
            rivePreviewMenuItems.append(item)
        }
        return sub
    }

    private func refreshRiveDebugMenuStates() {
        for item in rivePreviewMenuItems {
            if item.tag == -1 {
                item.state = (previewOverrideAction == nil) ? .on : .off
            } else if item.tag == 104 {
                item.state = (previewOverrideAction == .feeding && previewFoodLevel < 60) ? .on : .off
            } else if item.tag == SemanticPetAction.feeding.rawValue {
                item.state = (previewOverrideAction == .feeding && previewFoodLevel >= 60) ? .on : .off
            } else {
                item.state = (previewOverrideAction?.rawValue == item.tag) ? .on : .off
            }
        }
    }

    @objc private func forceReloadRiv() {
        reloadRiveSurfaceIfChanged(force: true)
    }

    @objc private func firePreviewBounce() {
        (petView as? RivePetView)?.triggerPreviewBounce()
    }

    @objc private func firePreviewStroke() {
        (petView as? RivePetView)?.triggerPreviewPetStroke()
    }

    @objc private func selectPreviewAction(_ sender: NSMenuItem) {
        if sender.tag == -1 {
            previewOverrideAction = nil
        } else if sender.tag == 104 {
            previewOverrideAction = .feeding
            previewFoodLevel = 40
        } else if let action = SemanticPetAction(rawValue: sender.tag) {
            previewOverrideAction = action
            previewFoodLevel = 100
        }
        rendererItem?.title = makeRendererStatusTitle()
        petView.apply(effectiveRenderCommand(from: lastRenderCommand))
    }

    private func effectiveRenderCommand(from base: RenderCommand) -> RenderCommand {
        guard let overrideAction = previewOverrideAction else { return base }
        let src = base.animationState
        let overriddenPosture: RestingPosture = overrideAction == .loaf ? .loafed
            : overrideAction == .feeding ? .standing
            : overrideAction == .sideRestLeft ? .sideRestLeft
            : overrideAction == .sideRestRight ? .sideRestRight
            : overrideAction == .rest ? .curled : .seated
        let overriddenMealPhase: FeedingVisualPhase = overrideAction == .feeding ? .liftingAndChewing : .none
        let overriddenState = PetAnimationState(
            action: overrideAction,
            posture: overriddenPosture,
            mealPhase: overriddenMealPhase,
            wandPhase: src.wandPhase,
            invitePhase: overrideAction == .invitation ? .inviting : src.invitePhase,
            mood: src.mood,
            foodLevel: overrideAction == .feeding ? previewFoodLevel : src.foodLevel,
            isHovering: src.isHovering,
            isInviting: overrideAction == .invitation,
            isWandGrabbing: src.isWandGrabbing,
            wandLookX: src.wandLookX,
            wandLookY: src.wandLookY,
            bounceCount: src.bounceCount,
            petStrokeCount: src.petStrokeCount
        )
        return RenderCommand(
            sheet: base.sheet,
            poseIndex: base.poseIndex,
            foodOverlayIndex: base.foodOverlayIndex,
            bounceOffset: base.bounceOffset,
            canvasStyle: (overrideAction == .invitation && !usingRiveRenderer) ? .invitation : base.canvasStyle,
            wandState: base.wandState,
            acceptsInvitationResponse: base.acceptsInvitationResponse,
            isPlayFocused: base.isPlayFocused,
            animationState: overriddenState
        )
    }

    // MARK: - Applying Coordinator Output & Dynamic Scheduling

    private func apply(_ step: CoordinatorStepResult) {
        if step.renderDirty {
            lastRenderCommand = step.renderCommand
            petView.apply(effectiveRenderCommand(from: step.renderCommand))
            syncWandView(with: step.renderCommand)
        }

        if step.bubbleDirty {
            applyBubble(step.bubbleState)
        }

        for announcement in step.announcements {
            NSAccessibility.post(
                element: NSApp as Any,
                notification: .announcementRequested,
                userInfo: [
                    .announcement: announcement,
                    .priority: NSAccessibilityPriorityLevel.medium.rawValue
                ]
            )
        }

        scheduleNextTick(for: step.scheduleDirective)
    }

    private func syncWandView(with command: RenderCommand) {
        let playFocused = command.isPlayFocused
        wandView.action = command.wandState
        wandView.isHidden = !playFocused
        petView.setAccessibilityElement(!playFocused)

        if playFocused && !wasPlayFocused {
            panel.allowsPlayFocus = true
            panel.makeKey()
            panel.makeFirstResponder(wandView)
        } else if !playFocused && wasPlayFocused {
            panel.makeFirstResponder(nil)
            panel.resignKey()
            panel.allowsPlayFocus = false
        }
        wasPlayFocused = playFocused
    }

    private func applyBubble(_ state: BubbleState) {
        if state.isVisible {
            bubble.apply(state)
            placeBubble()
            if !feedingPanel.isVisible {
                feedingPanel.alphaValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0
                feedingPanel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.16
                    feedingPanel.animator().alphaValue = 1
                }
            }
        } else if feedingPanel.isVisible {
            hoveringBubble = false
            feedingPanel.orderOut(nil)
        }
    }

    private func scheduleNextTick(for directive: ScheduleDirective) {
        timer?.invalidate()
        timer = nil
        switch directive {
        case .paused:
            return
        case .after(let interval):
            let delay = max(1.0 / 60.0, interval)
            let nextTimer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.apply(self.coordinator.tick())
                }
            }
            nextTimer.tolerance = delay >= 0.25 ? min(0.25, delay * 0.1) : 0.004
            RunLoop.main.add(nextTimer, forMode: .common)
            timer = nextTimer
        }
    }

    // MARK: - Window Positioning

    private func movePet(to point: CGPoint, holding anchor: CGPoint) {
        let origin = panel.frame.origin
        // Both points are in pet-view coordinates. Their difference is the remaining screen displacement.
        panel.setFrameOrigin(NSPoint(x: origin.x + point.x - anchor.x, y: origin.y + point.y - anchor.y))
        if feedingPanel.isVisible { placeBubble() }
    }

    private func keepPetOnScreen() {
        let frame = panel.frame
        let center = NSPoint(x: frame.midX, y: frame.midY)
        if !NSScreen.screens.contains(where: { $0.visibleFrame.contains(center) }) {
            guard let bounds = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
            panel.setFrameOrigin(NSPoint(
                x: max(bounds.minX, min(frame.minX, bounds.maxX - frame.width)),
                y: max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
            ))
        }
        placeBubble()
    }

    private func placeAtScreenEdge() {
        guard let screen = NSScreen.main else { return }
        let bounds = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: bounds.maxX - panel.frame.width - 20, y: bounds.minY + 20))
        placeBubble()
    }

    private func placeBubble() {
        guard let bounds = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let size = bubble.frame.size
        let above = panel.frame.maxY + 4
        let preferredY = above + size.height <= bounds.maxY - 6 ? above : panel.frame.minY - size.height - 4
        let frame = NSRect(
            x: max(bounds.minX + 6, min(bounds.maxX - size.width - 6, panel.frame.midX - size.width / 2)),
            y: max(bounds.minY + 6, min(bounds.maxY - size.height - 6, preferredY)),
            width: size.width,
            height: size.height
        )
        if feedingPanel.frame != frame {
            feedingPanel.setFrame(frame, display: true)
            feedingPanel.invalidateShadow()
        }
    }
}
