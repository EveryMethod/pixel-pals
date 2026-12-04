import Foundation
import CoreGraphics

public enum PendingIntent: Equatable {
    case feeding
    case petting
    case play
    case bounce
}

public enum QuietVariant: Equatable {
    case a
    case b
}

public enum ActiveAction: Equatable {
    case idle(frameIndex: Int, playing: Bool, breathingFrame: Int?)
    case breathReturn(frame: Int, target: Int)
    case bounce(until: TimeInterval)
    case quiet(variant: QuietVariant, index: Int)
    case leisure(LeisureAction)
    case expecting(index: Int)
    case feeding(index: Int)
    case petted(index: Int)
    case nuzzle(index: Int)
    case lick(index: Int)
    case invitation(InvitationAction)
    case wand(WandAction, announcedGrab: Bool)
}

public enum CanvasStyle: Equatable {
    case standard
    case invitation
}

public enum BubbleIcon: Equatable {
    case bowl
    case feather
}

public struct RenderCommand: Equatable {
    public let sheet: SheetID
    public let poseIndex: Int
    public let foodOverlayIndex: Int?
    public let bounceOffset: CGFloat
    public let canvasStyle: CanvasStyle
    public let wandState: WandAction?
    public let acceptsInvitationResponse: Bool
    public let isPlayFocused: Bool
    public let animationState: PetAnimationState

    public init(
        sheet: SheetID,
        poseIndex: Int,
        foodOverlayIndex: Int? = nil,
        bounceOffset: CGFloat = 0,
        canvasStyle: CanvasStyle = .standard,
        wandState: WandAction? = nil,
        acceptsInvitationResponse: Bool = false,
        isPlayFocused: Bool = false,
        animationState: PetAnimationState = PetAnimationState()
    ) {
        self.sheet = sheet
        self.poseIndex = poseIndex
        self.foodOverlayIndex = foodOverlayIndex
        self.bounceOffset = bounceOffset
        self.canvasStyle = canvasStyle
        self.wandState = wandState
        self.acceptsInvitationResponse = acceptsInvitationResponse
        self.isPlayFocused = isPlayFocused
        self.animationState = animationState
    }

    func withAnimationState(_ state: PetAnimationState) -> RenderCommand {
        RenderCommand(
            sheet: sheet,
            poseIndex: poseIndex,
            foodOverlayIndex: foodOverlayIndex,
            bounceOffset: bounceOffset,
            canvasStyle: canvasStyle,
            wandState: wandState,
            acceptsInvitationResponse: acceptsInvitationResponse,
            isPlayFocused: isPlayFocused,
            animationState: state
        )
    }
}

public struct BubbleState: Equatable {
    public let isVisible: Bool
    public let showsActions: Bool
    public let message: String?
    public let feedingButtonTitle: String
    public let feedingButtonIcon: BubbleIcon?
    public let feedingButtonEnabled: Bool
    public let feedingButtonAccessibilityLabel: String
    public let feedingButtonToolTip: String
    public let playButtonTitle: String
    public let playButtonEnabled: Bool
    public let playButtonToolTip: String
}

public struct MenuState: Equatable {
    public let relationshipTitle: String
    public let todayTitle: String
    public let feedingTitle: String
    public let feedingEnabled: Bool
    public let playTitle: String
    public let playEnabled: Bool
    public let playHelpEnabled: Bool
    public let feedingPromptsEnabled: Bool
    public let invitationEnabled: Bool
    public let invitationsEnabled: Bool
    public let visibilityTitle: String
}

public enum ScheduleDirective: Equatable {
    case paused
    case after(TimeInterval)
}

public struct CoordinatorStepResult: Equatable {
    public let renderCommand: RenderCommand
    public let renderDirty: Bool
    public let bubbleState: BubbleState
    public let bubbleDirty: Bool
    public let scheduleDirective: ScheduleDirective
    public let announcements: [String]
}

public final class PetBehaviorCoordinator {
    public let relationship: PetRelationship
    public let atlasManager: AtlasCacheManager
    public let manifest: SequenceManifest

    private let monotonicClock: MonotonicClock
    private let idleDelay: () -> TimeInterval
    private let nuzzleDelay: () -> TimeInterval
    private let invitationDelay: () -> TimeInterval
    private let reduceMotion: () -> Bool

    public private(set) var activeAction: ActiveAction
    public private(set) var pendingIntent: PendingIntent?
    public private(set) var isVisible: Bool = true
    public private(set) var isSleeping: Bool = false
    public private(set) var isHovering: Bool = false

    private var frameRemainingTime: TimeInterval = 0
    private var breathingRemainingTime: TimeInterval = 0
    private var lastTickAt: TimeInterval
    private var visibleSince: TimeInterval
    private var unattendedTime: TimeInterval = 0
    private var nextDrowsyAt: TimeInterval = 120
    private var nextRestAt: TimeInterval = 300
    private var nextIdleAction: Int = 0
    private var nextGlanceIsDown: Bool = false
    private var nextIdleAt: TimeInterval = .infinity
    private var nextNuzzleAt: TimeInterval
    private var invitationDue: TimeInterval
    private var invitationUnavailable: Bool = false

    private var feedbackText: String = ""
    private var feedbackUntil: TimeInterval = 0
    private var guideUntil: TimeInterval = 0
    private var controlsUntil: TimeInterval = 0

    private var gestureTracker = PetGestureTracker()
    private var pendingAnnouncements: [String] = []
    private var lastPublishedRender: RenderCommand?
    private var lastPublishedBubble: BubbleState?
    private var menuStateRecomputeCount: Int = 0
    private var bounceTriggerCount: Int = 0
    private var petStrokeTriggerCount: Int = 0

    public var menuBuildCount: Int { menuStateRecomputeCount }
    public var isGesturePressing: Bool { gestureTracker.isPressing }
    public var windowDragAnchor: CGPoint? { gestureTracker.dragAnchor }

    private var tickPeriod: TimeInterval {
        1.0 / max(1, manifest.tickRateHz)
    }

    public init(
        relationship: PetRelationship,
        atlasManager: AtlasCacheManager,
        manifest: SequenceManifest,
        monotonicClock: MonotonicClock = SystemMonotonicClock(),
        idleDelay: @escaping () -> TimeInterval = { .random(in: 10...15) },
        nuzzleDelay: @escaping () -> TimeInterval = { .random(in: 180...300) },
        invitationDelay: @escaping () -> TimeInterval = { .random(in: 1800...3600) },
        reduceMotion: @escaping () -> Bool = { false }
    ) {
        self.relationship = relationship
        self.atlasManager = atlasManager
        self.manifest = manifest
        self.monotonicClock = monotonicClock
        self.idleDelay = idleDelay
        self.nuzzleDelay = nuzzleDelay
        self.invitationDelay = invitationDelay
        self.reduceMotion = reduceMotion

        let now = monotonicClock.now()
        self.lastTickAt = now
        self.visibleSince = now
        self.nextNuzzleAt = now + 180
        self.invitationDue = now + invitationDelay()

        atlasManager.preloadResidentSheets()

        if let idleSpec = manifest.idle, atlasManager.acquire(idleSpec.sheet) != nil, !idleSpec.frames.isEmpty {
            self.activeAction = .idle(frameIndex: 0, playing: true, breathingFrame: nil)
            self.frameRemainingTime = Double(idleSpec.ticks[0]) / max(1, manifest.tickRateHz)
        } else {
            self.activeAction = .idle(frameIndex: 0, playing: false, breathingFrame: nil)
            self.frameRemainingTime = 0
            self.nextIdleAt = now + idleDelay()
        }

        if let globalError = manifest.globalError {
            self.feedbackText = globalError
            self.feedbackUntil = now + 5
        } else if relationship.consumeFeedingGuide() {
            self.guideUntil = now + 8
            self.feedbackText = "可以喂食，也可以长按或轻抚摸摸它"
            self.feedbackUntil = now + 8
            self.pendingAnnouncements.append("可以喂食，也可以长按或轻抚摸摸它")
        }

        syncActiveSheets()
    }

    // MARK: - Public Event Entrypoints

    @discardableResult
    public func currentStep(forcePublish: Bool = false) -> CoordinatorStepResult {
        buildStepResult(forcePublish: forcePublish)
    }

    @discardableResult
    public func tick() -> CoordinatorStepResult {
        let now = monotonicClock.now()
        guard isVisible, !isSleeping else {
            lastTickAt = now
            return buildStepResult()
        }

        let dt = max(0, now - lastTickAt)
        lastTickAt = now

        if isUserBusyForUnattended {
            unattendedTime = 0
        } else {
            unattendedTime += dt
        }

        // Check long-press gesture timer
        if gestureTracker.checkLongPress(now: now) == .pet {
            performPet(now: now)
        }

        advanceActiveAction(dt: dt, now: now)
        dispatchNextIfReady(now: now)
        updateBreathing(dt: dt)
        syncActiveSheets()
        _ = atlasManager.evictExpired()

        return buildStepResult()
    }

    @discardableResult
    public func handleHoverChanged(isHovering hovering: Bool) -> CoordinatorStepResult {
        let now = monotonicClock.now()
        let wasHovering = isHovering
        isHovering = hovering
        if wasHovering && !hovering {
            controlsUntil = now + 0.4
        } else if hovering {
            controlsUntil = max(controlsUntil, now + 0.4)
        }
        return buildStepResult()
    }

    @discardableResult
    public func handleMouseDown(at point: CGPoint, isOnCat: Bool) -> CoordinatorStepResult {
        gestureTracker.cancel()
        guard isVisible, !isSleeping, !isPlayInProgress, isOnCat else { return buildStepResult() }
        gestureTracker.begin(at: point, now: monotonicClock.now())
        return buildStepResult()
    }

    @discardableResult
    public func handleMouseDragged(to point: CGPoint, isOnCat: Bool) -> CoordinatorStepResult {
        guard isVisible, !isSleeping else { return buildStepResult() }
        let now = monotonicClock.now()
        if gestureTracker.drag(to: point, isOnCat: isOnCat, now: now) == .pet {
            performPet(now: now)
            syncActiveSheets()
        }
        return buildStepResult()
    }

    @discardableResult
    public func handleMouseUp(at point: CGPoint, isOnCat: Bool) -> CoordinatorStepResult {
        guard isVisible, !isSleeping else {
            gestureTracker.cancel()
            return buildStepResult()
        }
        let now = monotonicClock.now()
        switch gestureTracker.end(at: point, isOnCat: isOnCat, now: now) {
        case .pet:
            performPet(now: now)
        case .click:
            performClick(now: now)
        case .none:
            break
        }
        syncActiveSheets()
        return buildStepResult()
    }

    @discardableResult
    public func handleClick() -> CoordinatorStepResult {
        guard isVisible, !isSleeping else { return buildStepResult() }
        performClick(now: monotonicClock.now())
        syncActiveSheets()
        return buildStepResult()
    }

    @discardableResult
    public func handlePet() -> CoordinatorStepResult {
        guard isVisible, !isSleeping else { return buildStepResult() }
        performPet(now: monotonicClock.now())
        syncActiveSheets()
        return buildStepResult()
    }

    @discardableResult
    public func requestFeeding() -> CoordinatorStepResult {
        let now = monotonicClock.now()
        guard isVisible, !isSleeping else { return buildStepResult() }
        noteInteraction(now: now)
        guard !isPlayInProgress else {
            showFeedback("请先结束玩耍", now: now)
            return buildStepResult()
        }
        guard !isFeedingInProgress, pendingIntent != .petting, !isInvitationResponded else {
            showFeedback("稍等一下…", now: now)
            return buildStepResult()
        }
        guard let feedingSpec = manifest.feeding,
              manifest.isActionValid(.feeding),
              atlasManager.acquire(feedingSpec.sheet) != nil,
              atlasManager.acquire(feedingSpec.foodSheet) != nil else {
            showFeedback("暂时无法喂食，请稍后重试", for: 3, now: now)
            return buildStepResult()
        }
        guard relationship.snapshot().canFeed else {
            showFeedback("已经吃饱了", now: now)
            return buildStepResult()
        }

        feedbackUntil = 0
        guideUntil = 0
        gestureTracker.cancel()
        cancelUnrespondedInvitationIfNeeded()
        pendingIntent = .feeding
        if !hasBlockingActiveAction {
            startFeeding(now: now)
        }
        syncActiveSheets()
        return buildStepResult()
    }

    @discardableResult
    public func requestPlay() -> CoordinatorStepResult {
        let now = monotonicClock.now()
        noteInteraction(now: now)
        if isPlayInProgress {
            return endPlay()
        }
        guard isVisible, !isSleeping else { return buildStepResult() }
        guard !isFeedingInProgress, pendingIntent != .petting, !isPettedActive, !isInvitationResponded else {
            showFeedback("稍等一下，正在照料", now: now)
            return buildStepResult()
        }
        guard let wandSpec = manifest.wand,
              manifest.isActionValid(.wand),
              atlasManager.acquire(wandSpec.sheet) != nil,
              atlasManager.acquire(wandSpec.gazeSheet) != nil else {
            showFeedback("玩耍动作暂时不可用，仍可以喂食或摸摸", now: now)
            return buildStepResult()
        }

        feedbackUntil = 0
        gestureTracker.cancel()
        cancelUnrespondedInvitationIfNeeded()
        pendingIntent = .play
        if !hasBlockingActiveAction {
            startPlay(now: now)
        }
        syncActiveSheets()
        return buildStepResult()
    }

    @discardableResult
    public func moveWand(to point: CGPoint) -> CoordinatorStepResult {
        let now = monotonicClock.now()
        guard case .wand(var wand, var announced) = activeAction else {
            return buildStepResult()
        }
        wand.move(to: point)
        if wand.canGrab && !announced {
            announced = true
            showFeedback("停住，让它抓住试试", for: 2, now: now)
        }
        activeAction = .wand(wand, announcedGrab: announced)
        return buildStepResult()
    }

    @discardableResult
    public func endPlay() -> CoordinatorStepResult {
        if pendingIntent == .play {
            pendingIntent = nil
        }
        if case .wand(var wand, let announced) = activeAction {
            wand.cancel()
            activeAction = .wand(wand, announcedGrab: announced)
        }
        syncActiveSheets()
        return buildStepResult()
    }

    @discardableResult
    public func showPlayHelp() -> CoordinatorStepResult {
        showFeedback("拖动或用方向键移动，靠近猫爪停住；Esc 结束", for: 8, now: monotonicClock.now())
        return buildStepResult()
    }

    @discardableResult
    public func respondToInvitation() -> CoordinatorStepResult {
        let now = monotonicClock.now()
        guard isVisible, !isSleeping, !isPlayInProgress, !isFeedingInProgress else {
            return buildStepResult()
        }
        guard case .invitation(var inv) = activeAction, inv.respond() else {
            return buildStepResult()
        }
        gestureTracker.cancel()
        activeAction = .invitation(inv)
        let update = relationship.recordPetting()
        applyCareUpdate(update, now: now)
        if !update.didGrow {
            showFeedback("它很喜欢你的回应", now: now)
        }
        return buildStepResult()
    }

    @discardableResult
    public func toggleFeedingPrompts() -> CoordinatorStepResult {
        relationship.feedingPromptsEnabled.toggle()
        return buildStepResult()
    }

    @discardableResult
    public func toggleInvitations() -> CoordinatorStepResult {
        let now = monotonicClock.now()
        relationship.invitationsEnabled.toggle()
        restartInvitationWait(now: now)
        if !relationship.invitationsEnabled {
            cancelUnrespondedInvitationIfNeeded()
        }
        return buildStepResult()
    }

    @discardableResult
    public func toggleVisibility() -> CoordinatorStepResult {
        setVisible(!isVisible)
    }

    @discardableResult
    public func setVisible(_ visible: Bool) -> CoordinatorStepResult {
        let now = monotonicClock.now()
        restartInvitationWait(now: now)
        if !visible {
            isVisible = false
            isHovering = false
            cleanupForPause(now: now)
            _ = atlasManager.evictAllNonActiveOnDemand()
        } else {
            isVisible = true
            nextNuzzleAt = now + 180
            visibleSince = now
            lastTickAt = now
            if nextIdleAt.isInfinite || nextIdleAt <= now {
                nextIdleAt = now + idleDelay()
            }
        }
        syncActiveSheets()
        return buildStepResult()
    }

    @discardableResult
    public func handleWillSleep() -> CoordinatorStepResult {
        let now = monotonicClock.now()
        isSleeping = true
        isHovering = false
        restartInvitationWait(now: now)
        cleanupForPause(now: now)
        _ = atlasManager.evictAllNonActiveOnDemand()
        syncActiveSheets()
        return buildStepResult()
    }

    @discardableResult
    public func handleDidWake() -> CoordinatorStepResult {
        let now = monotonicClock.now()
        isSleeping = false
        restartInvitationWait(now: now)
        visibleSince = now
        lastTickAt = now
        syncActiveSheets()
        return buildStepResult()
    }

    @discardableResult
    public func handleScreenChanged() -> CoordinatorStepResult {
        gestureTracker.cancel()
        lastTickAt = monotonicClock.now()
        return endPlay()
    }

    @discardableResult
    public func handleMemoryPressure() -> CoordinatorStepResult {
        syncActiveSheets()
        _ = atlasManager.evictForMemoryPressure()
        return buildStepResult()
    }

    public func cancelGesture() {
        gestureTracker.cancel()
    }

    // MARK: - On-Demand Menu State (never called during tick!)

    public func makeMenuState() -> MenuState {
        menuStateRecomputeCount += 1
        let snap = relationship.snapshot()
        let stageTitle = Self.title(for: snap.stage)
        let feedingTitle = pendingIntent == .feeding ? "准备开饭…"
            : isFeedingActive ? "正在吃饭…"
            : snap.canFeed ? "喂食" : "已经吃饱了"
        let feedingEnabled = !isPlayInProgress && isVisible && !isSleeping
            && !isFeedingInProgress && pendingIntent != .petting
            && !isInvitationResponded && snap.canFeed

        let basePlayTitle = pendingIntent == .play ? "取消准备玩耍"
            : isWandActive ? "结束玩耍" : "玩一会儿"
        let canPlay = isVisible && !isSleeping && (isPlayInProgress ||
            (!isFeedingInProgress && pendingIntent != .petting && !isPettedActive && !isInvitationResponded))
        let playTitle: String
        if !canPlay && isVisible && !isSleeping {
            let reason = isFeedingInProgress ? "正在吃饭" : "正在亲近"
            playTitle = "玩一会儿（\(reason)，请稍候）"
        } else {
            playTitle = basePlayTitle
        }

        return MenuState(
            relationshipTitle: "相伴 \(snap.daysTogether) 天 · \(stageTitle)",
            todayTitle: snap.didGrowToday ? "今天：已经照料" : "今天：还没照料",
            feedingTitle: feedingTitle,
            feedingEnabled: feedingEnabled,
            playTitle: playTitle,
            playEnabled: canPlay,
            playHelpEnabled: isVisible && !isSleeping,
            feedingPromptsEnabled: relationship.feedingPromptsEnabled,
            invitationEnabled: acceptsInvitationResponse,
            invitationsEnabled: relationship.invitationsEnabled,
            visibilityTitle: isVisible ? "隐藏猫咪" : "显示猫咪"
        )
    }

    // MARK: - Internal State Predicates

    public var isPlayInProgress: Bool {
        pendingIntent == .play || isWandActive
    }

    private var isWandActive: Bool {
        if case .wand = activeAction { return true }
        return false
    }

    private var isFeedingActive: Bool {
        if case .feeding = activeAction { return true }
        return false
    }

    private var isFeedingInProgress: Bool {
        pendingIntent == .feeding || isFeedingActive
    }

    private var isPettedActive: Bool {
        if case .petted = activeAction { return true }
        return false
    }

    private var isInvitationResponded: Bool {
        if case .invitation(let inv) = activeAction { return inv.responded }
        return false
    }

    private var acceptsInvitationResponse: Bool {
        guard !isPlayInProgress, isVisible, !isSleeping, !isFeedingInProgress else { return false }
        if case .invitation(let inv) = activeAction {
            return inv.acceptsResponse
        }
        return false
    }

    private var isUserBusyForUnattended: Bool {
        isWandActive || isFeedingActive || isPettedActive
            || pendingIntent == .feeding || pendingIntent == .petting || pendingIntent == .play
    }

    private var hasBlockingActiveAction: Bool {
        switch activeAction {
        case .idle(_, let playing, _):
            return playing
        case .breathReturn, .bounce, .quiet, .leisure, .expecting, .feeding, .petted, .nuzzle, .lick, .invitation, .wand:
            return true
        }
    }

    // MARK: - Action Transitions

    private func performClick(now: TimeInterval) {
        noteInteraction(now: now)
        guard !isPlayInProgress else {
            showFeedback("请先结束玩耍", now: now)
            return
        }
        guard !isFeedingInProgress else {
            showFeedback("正在吃饭", now: now)
            return
        }
        if case .invitation(let inv) = activeAction {
            showFeedback(inv.acceptsResponse ? "可以长按或轻抚回应" : "稍等一下…", now: now)
            return
        }
        if hasBlockingActiveAction {
            if pendingIntent == nil {
                pendingIntent = .bounce
            }
        } else {
            startBounce(now: now)
        }
    }

    private func performPet(now: TimeInterval) {
        noteInteraction(now: now)
        guard !isPlayInProgress else {
            showFeedback("请先结束玩耍", now: now)
            return
        }
        if case .invitation(let inv) = activeAction {
            if inv.acceptsResponse {
                _ = respondToInvitation()
                return
            }
            if inv.responded {
                showFeedback("稍等一下…", now: now)
                return
            }
        }
        guard !isFeedingInProgress, pendingIntent != .petting else {
            showFeedback("稍等一下…", now: now)
            return
        }

        guard let pettedSpec = manifest.petted,
              manifest.isActionValid(.petted),
              atlasManager.acquire(pettedSpec.sheet) != nil else {
            showFeedback("抚摸动作暂时不可用，仍可以喂食或玩耍", for: 3, now: now)
            return
        }

        if pendingIntent == .bounce {
            pendingIntent = nil
        }

        if !isPettedActive {
            let needsQueue: Bool
            switch activeAction {
            case .idle(let frameIndex, let playing, _):
                needsQueue = playing && frameIndex > 0
            default:
                needsQueue = true
            }
            if needsQueue {
                pendingIntent = .petting
            } else {
                startPetting()
            }
        }
        applyCareUpdate(relationship.recordPetting(), now: now)
    }

    private func noteInteraction(now: TimeInterval) {
        unattendedTime = 0
        nextDrowsyAt = 120
        nextRestAt = 300
        if case .leisure(var leisure) = activeAction {
            leisure.wake()
            activeAction = .leisure(leisure)
            // If waking from a long hold frame, immediately clamp remaining hold time to returning base tick.
            if leisure.returningEarly {
                frameRemainingTime = min(frameRemainingTime, Double(leisure.frameTicks) * tickPeriod)
            }
        } else if case .idle(_, false, let breathFrame) = activeAction,
                  let frame = breathFrame, (1...22).contains(frame) {
            let target = frame < 12 ? 0 : 23
            activeAction = .breathReturn(frame: frame, target: target)
            frameRemainingTime = tickPeriod
        }
        nextIdleAt = now + idleDelay()
    }

    private func cancelUnrespondedInvitationIfNeeded() {
        if case .invitation(var inv) = activeAction {
            inv.cancel()
            if inv.phase == .finished {
                finishAction(now: monotonicClock.now())
            } else {
                activeAction = .invitation(inv)
            }
        }
    }

    private func cleanupForPause(now: TimeInterval) {
        pendingIntent = nil
        gestureTracker.cancel()
        feedbackUntil = 0
        controlsUntil = 0
        guideUntil = 0
        activeAction = .idle(frameIndex: 0, playing: false, breathingFrame: nil)
        frameRemainingTime = 0
        breathingRemainingTime = 0
        lastTickAt = now
    }

    private func startBounce(now: TimeInterval) {
        if pendingIntent == .bounce { pendingIntent = nil }
        bounceTriggerCount += 1
        activeAction = .bounce(until: now + 0.7)
        frameRemainingTime = tickPeriod
    }

    private func startPetting() {
        if pendingIntent == .petting { pendingIntent = nil }
        petStrokeTriggerCount += 1
        guard let spec = manifest.petted,
              manifest.isActionValid(.petted),
              atlasManager.acquire(spec.sheet) != nil,
              !spec.ticks.isEmpty else {
            finishAction(now: monotonicClock.now())
            return
        }
        activeAction = .petted(index: 0)
        frameRemainingTime = Double(spec.ticks[0]) * tickPeriod
    }

    private func startNuzzle(now: TimeInterval) {
        nextNuzzleAt = now + nuzzleDelay()
        petStrokeTriggerCount += 1
        guard let spec = manifest.nuzzle,
              manifest.isActionValid(.nuzzle),
              atlasManager.acquire(spec.sheet) != nil,
              !spec.ticks.isEmpty else {
            finishAction(now: now)
            return
        }
        activeAction = .nuzzle(index: 0)
        frameRemainingTime = Double(spec.ticks[0]) * tickPeriod
    }

    private func startLick(now: TimeInterval) {
        guard let spec = manifest.lick,
              manifest.isActionValid(.lick),
              atlasManager.acquire(spec.sheet) != nil,
              !spec.ticks.isEmpty else {
            finishAction(now: now)
            return
        }
        activeAction = .lick(index: 0)
        frameRemainingTime = Double(spec.ticks[0]) * tickPeriod
    }

    private func startFeeding(now: TimeInterval) {
        if pendingIntent == .feeding { pendingIntent = nil }
        guard let spec = manifest.feeding,
              manifest.isActionValid(.feeding),
              atlasManager.acquire(spec.sheet) != nil,
              atlasManager.acquire(spec.foodSheet) != nil else {
            showFeedback("暂时无法喂食，请稍后重试", now: now)
            finishAction(now: now)
            return
        }
        activeAction = .feeding(index: 0)
        frameRemainingTime = Double(spec.ticksPerFrame) * tickPeriod
    }

    private func startExpecting(now: TimeInterval) {
        guard let spec = manifest.feeding,
              manifest.isActionValid(.feeding),
              atlasManager.acquire(spec.sheet) != nil else {
            return
        }
        activeAction = .expecting(index: 0)
        frameRemainingTime = Double(spec.expectingTicksPerFrame) * tickPeriod
        showFeedback("想吃点东西啦", for: 5, now: now)
    }

    private func startPlay(now: TimeInterval) {
        if pendingIntent == .play { pendingIntent = nil }
        guard let spec = manifest.wand,
              manifest.isActionValid(.wand),
              atlasManager.acquire(spec.sheet) != nil,
              atlasManager.acquire(spec.gazeSheet) != nil else {
            showFeedback("玩耍动作暂时不可用，仍可以喂食或摸摸", now: now)
            finishAction(now: now)
            return
        }
        activeAction = .wand(WandAction(spec: spec), announcedGrab: false)
        showFeedback("移动玩具靠近猫爪，停住试试；Esc 结束", for: 5, now: now)
        lastTickAt = now
    }

    private func startLeisure(_ kind: LeisureAction.Kind, now: TimeInterval) {
        guard !reduceMotion(),
              manifest.isActionValid(kind.manifestKey),
              let track = manifest.leisure[kind.rawValue],
              atlasManager.acquire(track.sheet) != nil else {
            finishAction(now: now)
            return
        }
        let leisure = LeisureAction(kind: kind, track: track)
        activeAction = .leisure(leisure)
        frameRemainingTime = Double(leisure.frameTicks) * tickPeriod
    }

    private func startQuiet(_ variant: QuietVariant, now: TimeInterval) {
        guard let spec = manifest.quiet,
              manifest.isActionValid(.quiet),
              atlasManager.acquire(spec.sheet) != nil else {
            startIdleGlance(now: now)
            return
        }
        activeAction = .quiet(variant: variant, index: 0)
        frameRemainingTime = Double(spec.quietTicksPerFrame) * tickPeriod
    }

    private func startIdleGlance(now: TimeInterval) {
        guard let spec = manifest.idle,
              manifest.isActionValid(.idle),
              atlasManager.acquire(spec.sheet) != nil,
              !spec.ticks.isEmpty else {
            finishAction(now: now)
            return
        }
        activeAction = .idle(frameIndex: 0, playing: true, breathingFrame: nil)
        frameRemainingTime = Double(spec.ticks[0]) * tickPeriod
    }

    private func startInvitation(now: TimeInterval) {
        guard !invitationUnavailable, relationship.canInviteToday else { return }
        guard let spec = manifest.invitation,
              manifest.isActionValid(.invitation),
              atlasManager.acquire(spec.sheet) != nil else {
            invitationUnavailable = true
            showFeedback("亲近动作暂时不可用，仍可以摸摸或喂食", for: 3, now: now)
            return
        }
        guard let first = relationship.beginInvitation() else { return }
        activeAction = .invitation(InvitationAction(spec: spec))
        showFeedback(first ? "它开始主动找你亲近了，可以轻抚回应" : "它想和你亲近，可以轻抚回应", for: 4, now: now)
    }

    private func finishAction(now: TimeInterval) {
        activeAction = .idle(frameIndex: 0, playing: false, breathingFrame: nil)
        frameRemainingTime = 0
        breathingRemainingTime = 0
        nextIdleAt = now + idleDelay()
    }

    private func restartInvitationWait(now: TimeInterval) {
        invitationDue = now + invitationDelay()
        lastTickAt = now
    }

    // MARK: - Frame Advancement

    private func advanceActiveAction(dt: TimeInterval, now: TimeInterval) {
        switch activeAction {
        case .idle(let frameIndex, let playing, _):
            guard playing else { return }
            guard let spec = manifest.idle else {
                finishAction(now: now)
                return
            }
            frameRemainingTime -= dt
            guard frameRemainingTime <= 1e-6 else { return }
            if frameIndex < spec.frames.count - 1 {
                let next = frameIndex + 1
                activeAction = .idle(frameIndex: next, playing: true, breathingFrame: nil)
                frameRemainingTime = Double(spec.ticks[next]) * tickPeriod
            } else {
                finishAction(now: now)
            }

        case .breathReturn(let frame, let target):
            frameRemainingTime -= dt
            guard frameRemainingTime <= 1e-6 else { return }
            let nextFrame = frame == target ? frame : frame + (frame < target ? 1 : -1)
            if nextFrame == target {
                activeAction = .idle(frameIndex: 0, playing: false, breathingFrame: nil)
                frameRemainingTime = 0
            } else {
                activeAction = .breathReturn(frame: nextFrame, target: target)
                frameRemainingTime = tickPeriod
            }

        case .bounce(let until):
            if now >= until {
                finishAction(now: now)
            }

        case .wand(var wand, let announced):
            let hadSucceeded = wand.succeeded
            wand.advance(dt)
            if wand.succeeded && !hadSucceeded {
                let update = relationship.recordPlaying()
                applyCareUpdate(update, now: now, suppressDefaultFeedback: true)
                let growth = update.didGrow
                    ? (update.didAdvanceStage ? "，\(Self.title(for: update.snapshot.stage))啦！" : " · ♥ +1")
                    : "，玩得真开心！"
                showFeedback("抓住啦\(growth)", now: now)
            }
            if wand.isFinished {
                let succeeded = wand.succeeded
                finishAction(now: now)
                showFeedback(succeeded ? "玩耍结束，继续陪着你" : "玩耍结束，想玩时再来", for: 2, now: now)
            } else {
                activeAction = .wand(wand, announcedGrab: announced)
            }

        case .invitation(var inv):
            inv.advance(dt)
            if inv.phase == .finished {
                finishAction(now: now)
            } else {
                activeAction = .invitation(inv)
            }

        case .expecting(let index):
            guard let spec = manifest.feeding else {
                finishAction(now: now)
                return
            }
            frameRemainingTime -= dt
            guard frameRemainingTime <= 1e-6 else { return }
            let frames = spec.expectingFrames
            if index < frames.count - 1 {
                activeAction = .expecting(index: index + 1)
                frameRemainingTime = Double(spec.expectingTicksPerFrame) * tickPeriod
            } else {
                finishAction(now: now)
            }

        case .feeding(let index):
            guard let spec = manifest.feeding else {
                finishAction(now: now)
                return
            }
            frameRemainingTime -= dt
            guard frameRemainingTime <= 1e-6 else { return }
            let frames = spec.feedingFrames
            if index < frames.count - 1 {
                activeAction = .feeding(index: index + 1)
                frameRemainingTime = Double(spec.ticksPerFrame) * tickPeriod
            } else {
                if let update = relationship.completeFeeding() {
                    applyCareUpdate(update, now: now)
                    if !update.didGrow {
                        showFeedback("真好吃，吃饱啦！", now: now)
                    }
                }
                finishAction(now: now)
            }

        case .petted(let index):
            guard let spec = manifest.petted else {
                finishAction(now: now)
                return
            }
            frameRemainingTime -= dt
            guard frameRemainingTime <= 1e-6 else { return }
            if index < spec.frames.count - 1 {
                let next = index + 1
                activeAction = .petted(index: next)
                frameRemainingTime = Double(spec.ticks[next]) * tickPeriod
            } else {
                finishAction(now: now)
            }

        case .nuzzle(let index):
            guard let spec = manifest.nuzzle else {
                finishAction(now: now)
                return
            }
            frameRemainingTime -= dt
            guard frameRemainingTime <= 1e-6 else { return }
            if index < spec.frames.count - 1 {
                let next = index + 1
                activeAction = .nuzzle(index: next)
                frameRemainingTime = Double(spec.ticks[next]) * tickPeriod
            } else {
                finishAction(now: now)
            }

        case .lick(let index):
            guard let spec = manifest.lick else {
                finishAction(now: now)
                return
            }
            frameRemainingTime -= dt
            guard frameRemainingTime <= 1e-6 else { return }
            if index < spec.frames.count - 1 {
                let next = index + 1
                activeAction = .lick(index: next)
                frameRemainingTime = Double(spec.ticks[next]) * tickPeriod
            } else {
                finishAction(now: now)
            }

        case .leisure(var leisure):
            frameRemainingTime -= dt
            guard frameRemainingTime <= 1e-6 else { return }
            leisure.advanceFrame()
            if leisure.isFinished {
                finishAction(now: now)
            } else {
                activeAction = .leisure(leisure)
                frameRemainingTime = Double(leisure.frameTicks) * tickPeriod
            }

        case .quiet(let variant, let index):
            guard let spec = manifest.quiet else {
                finishAction(now: now)
                return
            }
            frameRemainingTime -= dt
            guard frameRemainingTime <= 1e-6 else { return }
            let count = variant == .a ? spec.quietAFrames.count : spec.quietBFrames.count
            if index < count - 1 {
                activeAction = .quiet(variant: variant, index: index + 1)
                frameRemainingTime = Double(spec.quietTicksPerFrame) * tickPeriod
            } else {
                finishAction(now: now)
            }
        }
    }

    private func dispatchNextIfReady(now: TimeInterval) {
        guard !hasBlockingActiveAction else { return }

        if let intent = pendingIntent {
            switch intent {
            case .feeding:
                startFeeding(now: now)
            case .petting:
                startPetting()
            case .play:
                startPlay(now: now)
            case .bounce:
                startBounce(now: now)
            }
            return
        }

        // Do not start autonomous actions mid-breath cycle.
        if case .idle(_, false, let breath) = activeAction, let b = breath, b > 0 && b != 23 {
            return
        }

        if !invitationUnavailable && relationship.canInviteToday && now >= invitationDue && now >= feedbackUntil {
            startInvitation(now: now)
        } else if now >= nextNuzzleAt && relationship.snapshot().stage != .initial {
            startNuzzle(now: now)
        } else if manifest.isActionValid(.feeding),
                  manifest.feeding != nil,
                  relationship.recordFeedingPrompt(visibleFor: now - visibleSince) {
            if let fSpec = manifest.feeding, atlasManager.acquire(fSpec.sheet) != nil {
                startExpecting(now: now)
            }
        } else if now >= nextIdleAt {
            if unattendedTime >= nextRestAt && !reduceMotion() && now >= feedbackUntil,
               manifest.isActionValid(.leisureRest),
               let track = manifest.leisure[LeisureAction.Kind.rest.rawValue],
               atlasManager.acquire(track.sheet) != nil {
                startLeisure(.rest, now: now)
                nextRestAt = unattendedTime + 300
            } else if unattendedTime >= nextDrowsyAt && !reduceMotion() && now >= feedbackUntil,
                      manifest.isActionValid(.leisureDrowsy),
                      let track = manifest.leisure[LeisureAction.Kind.drowsy.rawValue],
                      atlasManager.acquire(track.sheet) != nil {
                startLeisure(.drowsy, now: now)
                nextDrowsyAt = unattendedTime + 180
            } else {
                dispatchNextIdleRotation(now: now)
            }
        }
    }

    private func dispatchNextIdleRotation(now: TimeInterval) {
        switch nextIdleAction {
        case 0, 3, 6, 10:
            startQuiet(.a, now: now)
        case 2, 8:
            startQuiet(.b, now: now)
        case 1, 5, 12:
            if nextGlanceIsDown {
                startLeisure(.lookDown, now: now)
            } else {
                startIdleGlance(now: now)
            }
            nextGlanceIsDown.toggle()
        case 4, 13:
            startLeisure(.tail, now: now)
        case 7:
            startLeisure(.groom, now: now)
        case 9:
            startLeisure(.shift, now: now)
        case 11:
            startLeisure(.yawn, now: now)
        case 14:
            startLick(now: now)
        default:
            startLeisure(.stretch, now: now)
        }
        nextIdleAction = (nextIdleAction + 1) % 16
    }

    private func updateBreathing(dt: TimeInterval) {
        guard case .idle(let frameIndex, false, let currentBreath) = activeAction else { return }
        guard pendingIntent == nil,
              !reduceMotion(),
              let quietSpec = manifest.quiet,
              manifest.isActionValid(.quiet),
              atlasManager.acquire(quietSpec.sheet) != nil,
              !quietSpec.breathingFrames.isEmpty else {
            if currentBreath != nil {
                activeAction = .idle(frameIndex: frameIndex, playing: false, breathingFrame: nil)
            }
            breathingRemainingTime = 0
            return
        }

        let stepSeconds = Double(quietSpec.breathingTicksPerFrame) * tickPeriod
        if let current = currentBreath {
            breathingRemainingTime -= dt
            if breathingRemainingTime <= 1e-6 {
                let next = (current + 1) % quietSpec.breathingFrames.count
                activeAction = .idle(frameIndex: frameIndex, playing: false, breathingFrame: next)
                breathingRemainingTime = stepSeconds
            }
        } else {
            activeAction = .idle(frameIndex: frameIndex, playing: false, breathingFrame: 0)
            breathingRemainingTime = stepSeconds
        }
    }

    // MARK: - Active Sheet Pinning

    private func syncActiveSheets() {
        var active: Set<SheetID> = []
        switch activeAction {
        case .idle, .breathReturn, .bounce, .quiet:
            break
        case .leisure(let l):
            active.insert(l.sheet)
        case .expecting:
            if let f = manifest.feeding { active.insert(f.sheet) }
        case .feeding:
            if let f = manifest.feeding {
                active.insert(f.sheet)
                active.insert(f.foodSheet)
            }
        case .petted:
            if let s = manifest.petted { active.insert(s.sheet) }
        case .nuzzle:
            if let s = manifest.nuzzle { active.insert(s.sheet) }
        case .lick:
            if let s = manifest.lick { active.insert(s.sheet) }
        case .invitation:
            if let s = manifest.invitation { active.insert(s.sheet) }
        case .wand:
            if let s = manifest.wand {
                active.insert(s.sheet)
                active.insert(s.gazeSheet)
            }
        }
        atlasManager.setActiveSheets(active)
    }

    // MARK: - Care & Feedback

    private func applyCareUpdate(
        _ update: PetRelationship.Update,
        now: TimeInterval,
        suppressDefaultFeedback: Bool = false
    ) {
        if update.didAdvanceStage && update.snapshot.stage == .familiar {
            nextNuzzleAt = now
        }
        if update.didAdvanceStage && update.snapshot.stage == .trusted && relationship.invitationsEnabled {
            invitationDue = now
        }
        guard update.didGrow, !suppressDefaultFeedback else { return }
        let stage = Self.title(for: update.snapshot.stage)
        let visualText = update.didAdvanceStage ? "\(stage)啦！" : "♥ +1"
        let announcement = update.didAdvanceStage
            ? "你们的关系已变为\(stage)。"
            : "亲密天数增加一天。"
        showFeedback(visualText, announcement: announcement, now: now)
    }

    private func showFeedback(
        _ text: String,
        for seconds: TimeInterval = 1.8,
        announcement: String? = nil,
        now: TimeInterval
    ) {
        guard isVisible, !isSleeping else { return }
        feedbackUntil = now + seconds
        feedbackText = text
        pendingAnnouncements.append(announcement ?? text)
    }

    private static func title(for stage: PetRelationship.Stage) -> String {
        switch stage {
        case .initial: return "初识"
        case .familiar: return "熟悉"
        case .trusted: return "信任"
        }
    }

    // MARK: - Projections (Render, Bubble, Schedule)

    private func buildStepResult(forcePublish: Bool = false) -> CoordinatorStepResult {
        let now = monotonicClock.now()
        let render = computeRenderCommand(now: now)
        let bubble = computeBubbleState(now: now)
        let schedule = computeScheduleDirective(now: now)

        let renderDirty = forcePublish || render != lastPublishedRender
        let bubbleDirty = forcePublish || bubble != lastPublishedBubble
        lastPublishedRender = render
        lastPublishedBubble = bubble

        let announcements = pendingAnnouncements
        pendingAnnouncements.removeAll()

        return CoordinatorStepResult(
            renderCommand: render,
            renderDirty: renderDirty,
            bubbleState: bubble,
            bubbleDirty: bubbleDirty,
            scheduleDirective: schedule,
            announcements: announcements
        )
    }

    private func computeRenderCommand(now: TimeInterval) -> RenderCommand {
        let base = computeSpriteRenderCommand(now: now)
        return base.withAnimationState(computeAnimationState())
    }

    private func computeAnimationState() -> PetAnimationState {
        let mood: Double
        switch relationship.snapshot().stage {
        case .initial: mood = 35
        case .familiar: mood = 68
        case .trusted: mood = 95
        }

        let action: SemanticPetAction
        var foodLevel: Double = 100
        var isWandGrabbing = false
        var wandLookX: Double? = nil
        var wandLookY: Double? = nil

        switch activeAction {
        case .idle, .breathReturn, .bounce, .quiet:
            action = .idle
        case .petted:
            action = .petted
        case .nuzzle:
            action = .nuzzle
        case .lick:
            action = .lick
        case .expecting:
            action = .expecting
        case .feeding(let index):
            action = .feeding
            if let spec = manifest.feeding {
                let portions = spec.feedingPortions
                if !portions.isEmpty {
                    let clampedIndex = min(max(0, index), portions.count - 1)
                    let consumed = Double(portions[clampedIndex])
                    let total = Double(max(1, spec.bites))
                    foodLevel = max(0, min(100, (1.0 - consumed / total) * 100.0))
                }
            }
        case .invitation:
            action = .invitation
        case .wand(let wand, _):
            action = .play
            isWandGrabbing = wand.phase == .grabbing
            let area = wand.area
            if area.width > 0, area.height > 0 {
                let pt = wand.displayTarget
                let nx = ((pt.x - area.minX) / area.width) * 200.0 - 100.0
                // AppKit Y increases upward; Rive lookY is -100 (up) to +100 (down).
                let ny = (1.0 - (pt.y - area.minY) / area.height) * 200.0 - 100.0
                wandLookX = max(-100, min(100, nx))
                wandLookY = max(-100, min(100, ny))
            }
        case .leisure(let leisure):
            switch leisure.kind {
            case .tail: action = .tail
            case .lookDown: action = .lookDown
            case .shift: action = .shift
            case .yawn: action = .yawn
            case .stretch: action = .stretch
            case .groom: action = .groom
            case .rest: action = .rest
            case .drowsy: action = .drowsy
            }
        }

        return PetAnimationState(
            action: action,
            mood: mood,
            foodLevel: foodLevel,
            isHovering: isHovering,
            isInviting: acceptsInvitationResponse,
            isWandGrabbing: isWandGrabbing,
            wandLookX: wandLookX,
            wandLookY: wandLookY,
            bounceCount: bounceTriggerCount,
            petStrokeCount: petStrokeTriggerCount
        )
    }

    private func computeSpriteRenderCommand(now: TimeInterval) -> RenderCommand {
        switch activeAction {
        case .wand(let wand, _):
            if let spec = manifest.wand {
                if let pose = wand.pose {
                    if pose == spec.leftBasePose || pose == spec.rightBasePose {
                        return RenderCommand(
                            sheet: .idle,
                            poseIndex: 0,
                            wandState: wand,
                            isPlayFocused: true
                        )
                    }
                    return RenderCommand(
                        sheet: spec.sheet,
                        poseIndex: pose,
                        wandState: wand,
                        isPlayFocused: true
                    )
                }
                return RenderCommand(
                    sheet: spec.gazeSheet,
                    poseIndex: wand.gazePoseIndex,
                    wandState: wand,
                    isPlayFocused: true
                )
            }
            return RenderCommand(sheet: .idle, poseIndex: 0, wandState: wand, isPlayFocused: true)

        case .invitation(let inv):
            return RenderCommand(
                sheet: inv.spec.sheet,
                poseIndex: inv.currentPose,
                canvasStyle: .invitation,
                acceptsInvitationResponse: acceptsInvitationResponse
            )

        case .expecting(let index):
            if let spec = manifest.feeding {
                let frames = spec.expectingFrames
                let pose = index < frames.count ? frames[index] : 0
                if pose != 0 && pose != spec.coreLast {
                    return RenderCommand(sheet: spec.sheet, poseIndex: pose)
                }
            }
            return RenderCommand(sheet: .idle, poseIndex: 0)

        case .feeding(let index):
            if let spec = manifest.feeding {
                let frames = spec.feedingFrames
                let pose = index < frames.count ? frames[index] : 0
                if pose != 0 && pose != spec.coreLast {
                    return RenderCommand(
                        sheet: spec.sheet,
                        poseIndex: pose,
                        foodOverlayIndex: spec.foodOverlayIndex(forPlayIndex: index)
                    )
                }
            }
            return RenderCommand(sheet: .idle, poseIndex: 0)

        case .petted(let index):
            if let spec = manifest.petted, index < spec.frames.count {
                return RenderCommand(sheet: spec.sheet, poseIndex: spec.frames[index])
            }
            return RenderCommand(sheet: .idle, poseIndex: 0)

        case .nuzzle(let index):
            if let spec = manifest.nuzzle, index < spec.frames.count {
                return RenderCommand(sheet: spec.sheet, poseIndex: spec.frames[index])
            }
            return RenderCommand(sheet: .idle, poseIndex: 0)

        case .lick(let index):
            if let spec = manifest.lick, index < spec.frames.count {
                return RenderCommand(sheet: spec.sheet, poseIndex: spec.frames[index])
            }
            return RenderCommand(sheet: .idle, poseIndex: 0)

        case .leisure(let leisure):
            return RenderCommand(sheet: leisure.sheet, poseIndex: leisure.currentPose)

        case .quiet(let variant, let index):
            if let spec = manifest.quiet {
                let frames = variant == .a ? spec.quietAFrames : spec.quietBFrames
                if index < frames.count {
                    return RenderCommand(sheet: spec.sheet, poseIndex: frames[index])
                }
            }
            return RenderCommand(sheet: .idle, poseIndex: 0)

        case .breathReturn(let frame, _):
            if let spec = manifest.quiet, frame >= 0, frame < spec.breathingFrames.count {
                return RenderCommand(sheet: spec.sheet, poseIndex: spec.breathingFrames[frame])
            }
            return RenderCommand(sheet: .idle, poseIndex: 0)

        case .bounce(let until):
            let remaining = until - now
            let offset: CGFloat = (remaining > 0 && remaining < 0.7)
                ? CGFloat(6 * sin(.pi * remaining / 0.7))
                : 0
            return RenderCommand(sheet: .idle, poseIndex: 0, bounceOffset: offset)

        case .idle(let frameIndex, let playing, let breathingFrame):
            if !playing, let breath = breathingFrame,
               let spec = manifest.quiet, breath >= 0, breath < spec.breathingFrames.count {
                return RenderCommand(sheet: spec.sheet, poseIndex: spec.breathingFrames[breath])
            }
            if let spec = manifest.idle, frameIndex >= 0, frameIndex < spec.frames.count {
                return RenderCommand(sheet: spec.sheet, poseIndex: spec.frames[frameIndex])
            }
            return RenderCommand(sheet: .idle, poseIndex: 0)
        }
    }

    private func computeBubbleState(now: TimeInterval) -> BubbleState {
        let canFeed = relationship.snapshot().canFeed
        let feedingStatusTitle = pendingIntent == .feeding ? "准备开饭…"
            : isFeedingActive ? "正在吃饭…"
            : canFeed ? "喂食" : "已经吃饱了"
        let feedingEnabled = !isPlayInProgress && isVisible && !isSleeping
            && !isFeedingInProgress && pendingIntent != .petting
            && !isInvitationResponded && canFeed

        let feedingButtonTitle = pendingIntent == .play ? "准备玩耍…"
            : isWandActive ? "玩耍中"
            : canFeed ? "喂食" : "吃饱啦"
        let feedingIcon: BubbleIcon? = isPlayInProgress ? nil : .bowl

        let playTitle = pendingIntent == .play ? "取消准备玩耍"
            : isWandActive ? "结束玩耍" : "玩一会儿"
        let canPlay = isVisible && !isSleeping && (isPlayInProgress ||
            (!isFeedingInProgress && pendingIntent != .petting && !isPettedActive && !isInvitationResponded))
        let playButtonTitle = pendingIntent == .play ? "取消" : playTitle

        let wantsControls = isPlayInProgress || isHovering || now < guideUntil || now < controlsUntil
        let feeding = isFeedingInProgress
        let busy = feeding || pendingIntent == .petting || isPettedActive || isInvitationResponded
        let hasFeedback = now < feedbackUntil
        let message: String? = hasFeedback ? feedbackText : busy ? (feeding ? feedingStatusTitle : "正在亲近…") : nil
        let show = isVisible && !isSleeping && (wantsControls || hasFeedback)

        return BubbleState(
            isVisible: show,
            showsActions: wantsControls && !busy,
            message: message,
            feedingButtonTitle: feedingButtonTitle,
            feedingButtonIcon: feedingIcon,
            feedingButtonEnabled: feedingEnabled,
            feedingButtonAccessibilityLabel: isPlayInProgress ? feedingButtonTitle : feedingStatusTitle,
            feedingButtonToolTip: isPlayInProgress ? "结束玩耍后可以喂食" : feedingStatusTitle,
            playButtonTitle: playButtonTitle,
            playButtonEnabled: canPlay,
            playButtonToolTip: "拖动或用方向键移动玩具，靠近猫爪停住；Esc 结束"
        )
    }

    private func computeScheduleDirective(now: TimeInterval) -> ScheduleDirective {
        guard isVisible, !isSleeping else {
            return .paused
        }

        var nextDelay: TimeInterval = .infinity

        func consider(_ candidate: TimeInterval) {
            if candidate.isFinite {
                nextDelay = min(nextDelay, max(tickPeriod, candidate))
            }
        }

        // Gesture long-press check
        if let pressDelay = gestureTracker.remainingLongPressDelay(now: now) {
            consider(pressDelay)
        }

        // Active action pacing
        switch activeAction {
        case .wand, .invitation, .bounce, .breathReturn:
            consider(tickPeriod)
        case .idle(_, true, _), .quiet, .leisure, .expecting, .feeding, .petted, .nuzzle, .lick:
            consider(frameRemainingTime)
        case .idle(_, false, let breathingFrame):
            if breathingFrame != nil {
                consider(breathingRemainingTime)
            } else if pendingIntent != nil {
                consider(tickPeriod)
            } else {
                // Static idle (e.g. reduceMotion or quiet sheet unavailable): wake only for next scheduled event.
                consider(nextIdleAt - now)
                if relationship.snapshot().stage != .initial {
                    consider(nextNuzzleAt - now)
                }
                if !invitationUnavailable && relationship.canInviteToday {
                    consider(invitationDue - now)
                }
                if relationship.feedingPromptsEnabled && relationship.snapshot().canFeed {
                    let promptRemaining = 600 - (now - visibleSince)
                    if promptRemaining > 0 {
                        consider(promptRemaining)
                    }
                }
            }
        }

        // UI expiry deadlines (feedback, hover grace, guide)
        if feedbackUntil > now {
            consider(feedbackUntil - now)
        }
        if !isHovering && controlsUntil > now {
            consider(controlsUntil - now)
        }
        if guideUntil > now {
            consider(guideUntil - now)
        }

        // On-demand atlas idle eviction deadline
        if let evictionDelay = atlasManager.nextEvictionDelay() {
            consider(evictionDelay)
        }

        if !nextDelay.isFinite {
            nextDelay = 10.0
        }
        return .after(nextDelay)
    }
}
