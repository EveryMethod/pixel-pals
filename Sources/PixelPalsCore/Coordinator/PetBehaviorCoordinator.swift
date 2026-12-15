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
    case loafTransition(target: RestingPosture, remaining: TimeInterval)
    case loafPetted(remaining: TimeInterval)
    case sleepPetted(posture: RestingPosture, remaining: TimeInterval)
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

    private var usesSpriteSheets: Bool
    private let monotonicClock: MonotonicClock
    private let idleDelay: () -> TimeInterval
    private let nuzzleDelay: () -> TimeInterval
    private let invitationDelay: () -> TimeInterval
    private let reduceMotion: () -> Bool

    public private(set) var activeAction: ActiveAction = .idle(frameIndex: 0, playing: false, breathingFrame: nil)
    public private(set) var restingPosture: RestingPosture = .seated
    public private(set) var pendingIntent: PendingIntent?
    public private(set) var isVisible: Bool = true
    public private(set) var isSleeping: Bool = false
    public private(set) var isHovering: Bool = false

    private enum RecentCareContext: Equatable {
        case none
        case meal
        case petting
        case wandPlay
        case invitation
    }

    private enum AutonomousChoice: Equatable {
        case staySeatedQuietly
        case quietPresenceA
        case quietPresenceB
        case glanceOrLookDown
        case tailSway
        case postureShift
        case groomPaw
        case lickWash
        case scratchEar
        case kneadIntoLoaf
        case settleLoaf
        case singleYawn
        case seatedStretch
        case lateralSleep
    }

    private var frameRemainingTime: TimeInterval = 0
    private var breathingRemainingTime: TimeInterval = 0
    private var lastTickAt: TimeInterval
    private var visibleSince: TimeInterval
    private var unattendedTime: TimeInterval = 0
    private var nextDrowsyAt: TimeInterval = 120
    private var nextRestAt: TimeInterval = 300
    private var recentCareContext: RecentCareContext = .none
    private var lastCareCompletedAt: TimeInterval = -.infinity
    private var companionshipStep: UInt64 = 0
    private var lastAutonomousChoice: AutonomousChoice? = nil
    private var hasShownPreSleepCueSinceInteraction: Bool = false
    private var pettingCount = 0
    private var nextSideRestFacesLeft = true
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
    private var loafRestCyclesRemaining: Int = 0

    // Nominal physical durations aligned 1:1 with compiled Rive posture paths.
    public static let loafLoweringDuration: TimeInterval = 1.20
    public static let loafRiseDuration: TimeInterval = 1.20
    public static let loafPettedDuration: TimeInterval = 2.20
    public static let sleepPettedDuration: TimeInterval = 1.60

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
        usesSpriteSheets: Bool = true,
        monotonicClock: MonotonicClock = SystemMonotonicClock(),
        idleDelay: @escaping () -> TimeInterval = { .random(in: 10...15) },
        nuzzleDelay: @escaping () -> TimeInterval = { .random(in: 180...300) },
        invitationDelay: @escaping () -> TimeInterval = { .random(in: 1800...3600) },
        reduceMotion: @escaping () -> Bool = { false }
    ) {
        self.relationship = relationship
        self.atlasManager = atlasManager
        self.manifest = manifest
        self.usesSpriteSheets = usesSpriteSheets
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

        if usesSpriteSheets { atlasManager.preloadResidentSheets() }

        if let idleSpec = manifest.idle, artworkAvailable(idleSpec.sheet), !idleSpec.frames.isEmpty {
            self.activeAction = .idle(frameIndex: 0, playing: true, breathingFrame: nil)
            self.frameRemainingTime = Double(idleSpec.ticks[0]) / max(1, manifest.tickRateHz)
        } else {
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
              artworkAvailable(feedingSpec.sheet),
              artworkAvailable(feedingSpec.foodSheet) else {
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
        leaveLoafPostureForSeatedCare(now: now)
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
              artworkAvailable(wandSpec.sheet),
              artworkAvailable(wandSpec.gazeSheet) else {
            showFeedback("玩耍动作暂时不可用，仍可以喂食或摸摸", now: now)
            return buildStepResult()
        }

        feedbackUntil = 0
        gestureTracker.cancel()
        cancelUnrespondedInvitationIfNeeded()
        leaveLoafPostureForSeatedCare(now: now)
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
        guard isWandActive else { return buildStepResult() }
        // Pointer events can arrive faster than the timer. Elapsed dwell belongs to the previous target.
        let dt = max(0, now - lastTickAt)
        lastTickAt = now
        advanceActiveAction(dt: dt, now: now)
        guard case .wand(var wand, var announced) = activeAction else {
            syncActiveSheets()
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
        petStrokeTriggerCount += 1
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
        switch activeAction {
        case .petted, .loafPetted, .sleepPetted: return true
        default: return false
        }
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
        case .breathReturn, .bounce, .quiet, .leisure, .loafTransition, .loafPetted, .sleepPetted, .expecting, .feeding, .petted, .nuzzle, .lick, .invitation, .wand:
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
        if case .loafTransition = activeAction {
            // Mid-lowering or mid-rising tap: immediate subtle micro-feedback without reversing support limbs.
            bounceTriggerCount += 1
            return
        }
        if case .loafPetted = activeAction {
            bounceTriggerCount += 1
            return
        }
        if case .sleepPetted = activeAction {
            bounceTriggerCount += 1
            return
        }
        if case .leisure(let leisure) = activeAction {
            switch leisure.kind {
            case .sideRestLeft, .sideRestRight, .rest:
                guard !usesSpriteSheets else { break }
                // Gentle tap on a sleeping cat gives soft micro-feedback and wakes via foreleg-prop stretch (never 0ms snap to seated!).
                bounceTriggerCount += 1
                startLeisure(leisure.kind == .sideRestRight ? .stretchRight : .stretch, now: now)
                frameRemainingTime = min(frameRemainingTime, tickPeriod)
                return
            case .stretch, .stretchRight:
                // Mid-stretch tap gives instant micro-feedback while weight-bearing limbs complete forward to safe paw landing.
                bounceTriggerCount += 1
                return
            default:
                break
            }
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
              artworkAvailable(pettedSpec.sheet) else {
            showFeedback("抚摸动作暂时不可用，仍可以喂食或玩耍", for: 3, now: now)
            return
        }

        if pendingIntent == .bounce {
            pendingIntent = nil
        }

        // Mid-transition touch: instant ear/face micro-feedback while weight-bearing limbs complete forward
        // to the nearest safe steady posture (loafed when lowering, seated when rising).
        if case .loafTransition(let target, let remaining) = activeAction {
            petStrokeTriggerCount += 1
            if target == .loafed {
                restingPosture = .loafed
                loafRestCyclesRemaining = 2
                activeAction = .loafPetted(remaining: max(0, remaining) + Self.loafPettedDuration)
                frameRemainingTime = max(0, remaining) + Self.loafPettedDuration
            } else {
                restingPosture = .seated
                loafRestCyclesRemaining = 0
                startPetting(triggerStroke: false, extraLeadIn: max(0, remaining))
            }
            applyCareUpdate(relationship.recordPetting(), now: now)
            return
        }

        // Steady loafed posture: respond in place with pressed ears & squinted eyes and stay loafed.
        if restingPosture == .loafed {
            if !isPettedActive {
                petStrokeTriggerCount += 1
                loafRestCyclesRemaining = 2
                activeAction = .loafPetted(remaining: Self.loafPettedDuration)
                frameRemainingTime = Self.loafPettedDuration
            }
            applyCareUpdate(relationship.recordPetting(), now: now)
            return
        }

        // Sleeping posture (left/right lateral or curled): respond in place on the floor without popping upright, then wake gently.
        if !usesSpriteSheets {
            if case .sleepPetted = activeAction {
                applyCareUpdate(relationship.recordPetting(), now: now)
                return
            }
            if case .leisure(let leisure) = activeAction {
                switch leisure.kind {
                case .sideRestLeft, .sideRestRight, .rest:
                    let sleepPosture: RestingPosture = leisure.kind == .sideRestRight ? .sideRestRight
                        : (leisure.kind == .sideRestLeft ? .sideRestLeft : .curled)
                    restingPosture = sleepPosture
                    petStrokeTriggerCount += 1
                    activeAction = .sleepPetted(posture: sleepPosture, remaining: Self.sleepPettedDuration)
                    frameRemainingTime = Self.sleepPettedDuration
                    applyCareUpdate(relationship.recordPetting(), now: now)
                    return
                case .stretch, .stretchRight:
                    // Mid-stretch pet: instant ear/body stroke feedback while limbs finish forward paw-planting into seated petting.
                    petStrokeTriggerCount += 1
                    pendingIntent = .petting
                    applyCareUpdate(relationship.recordPetting(), now: now)
                    return
                default:
                    break
                }
            }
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
            switch leisure.kind {
            case .knead, .washFace, .scratchEar:
                finishAction(now: now)
                return
            case .yawn:
                if !usesSpriteSheets {
                    finishAction(now: now)
                    return
                }
            case .sideRestLeft, .sideRestRight:
                if usesSpriteSheets {
                    finishAction(now: now)
                }
                return
            case .rest:
                if !usesSpriteSheets {
                    return
                }
            case .stretch, .stretchRight:
                // Never rewind stretch frames backward; clamp any peak hold so forward paw landing completes naturally.
                frameRemainingTime = min(frameRemainingTime, Double(leisure.track.baseTicks) * tickPeriod)
                nextIdleAt = now + idleDelay()
                return
            case .loaf:
                return
            default: break
            }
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

    private func leaveLoafPostureForSeatedCare(now: TimeInterval) {
        if case .loafTransition = activeAction {
            restingPosture = .seated
            loafRestCyclesRemaining = 0
            finishAction(now: now)
        } else if case .leisure(let l) = activeAction,
                  (l.kind == .sideRestLeft || l.kind == .sideRestRight || l.kind == .rest) {
            restingPosture = .seated
            finishAction(now: now)
        } else if restingPosture == .loafed && !isPettedActive {
            restingPosture = .seated
            loafRestCyclesRemaining = 0
            if case .bounce = activeAction {
                finishAction(now: now)
            }
        }
    }

    private func cleanupForPause(now: TimeInterval) {
        pendingIntent = nil
        gestureTracker.cancel()
        feedbackUntil = 0
        controlsUntil = 0
        guideUntil = 0
        restingPosture = .seated
        loafRestCyclesRemaining = 0
        activeAction = .idle(frameIndex: 0, playing: false, breathingFrame: nil)
        frameRemainingTime = 0
        breathingRemainingTime = 0
        lastTickAt = now
    }

    private func startBounce(now: TimeInterval) {
        if pendingIntent == .bounce { pendingIntent = nil }
        bounceTriggerCount += 1
        if restingPosture == .loafed {
            loafRestCyclesRemaining = max(loafRestCyclesRemaining, 2)
            activeAction = .bounce(until: now + 0.55)
        } else {
            activeAction = .bounce(until: now + 0.7)
        }
        frameRemainingTime = tickPeriod
    }

    private func startPetting(triggerStroke: Bool = true, extraLeadIn: TimeInterval = 0) {
        if pendingIntent == .petting { pendingIntent = nil }
        if triggerStroke {
            petStrokeTriggerCount += 1
        }
        guard let spec = manifest.petted,
              manifest.isActionValid(.petted),
              artworkAvailable(spec.sheet),
              !spec.ticks.isEmpty else {
            finishAction(now: monotonicClock.now())
            return
        }
        pettingCount += 1
        activeAction = .petted(index: 0)
        frameRemainingTime = Double(spec.ticks[0]) * tickPeriod + extraLeadIn
    }

    private func startNuzzle(now: TimeInterval) {
        nextNuzzleAt = now + nuzzleDelay()
        petStrokeTriggerCount += 1
        guard let spec = manifest.nuzzle,
              manifest.isActionValid(.nuzzle),
              artworkAvailable(spec.sheet),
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
              artworkAvailable(spec.sheet),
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
              artworkAvailable(spec.sheet),
              artworkAvailable(spec.foodSheet) else {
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
              artworkAvailable(spec.sheet) else {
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
              artworkAvailable(spec.sheet),
              artworkAvailable(spec.gazeSheet) else {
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
              let track = manifest.leisure[kind.spriteKind.rawValue],
              artworkAvailable(track.sheet) else {
            finishAction(now: now)
            return
        }
        if kind == .loaf {
            loafRestCyclesRemaining = 2
            if restingPosture == .loafed {
                finishAction(now: now)
            } else {
                activeAction = .loafTransition(target: .loafed, remaining: Self.loafLoweringDuration)
                frameRemainingTime = Self.loafLoweringDuration
            }
            return
        }
        loafRestCyclesRemaining = 0
        switch kind {
        case .sideRestLeft:
            restingPosture = .sideRestLeft
        case .sideRestRight:
            restingPosture = .sideRestRight
        case .rest:
            restingPosture = .curled
        case .stretch:
            if restingPosture != .sideRestLeft && restingPosture != .curled {
                restingPosture = .seated
            }
        case .stretchRight:
            restingPosture = .sideRestRight
        default:
            restingPosture = .seated
        }
        let effectiveTrack: LeisureTrackSpec
        if !usesSpriteSheets {
            switch kind {
            case .knead:
                // Full 3-cycle 5-toed alternating kneading + wrist-fold settle into loaf.15 (104 ticks = 4.33s < 5.0s)
                effectiveTrack = LeisureTrackSpec(sheet: track.sheet, frames: Array(0..<26), baseTicks: 4)
            case .yawn:
                // Single non-looping asymmetric yawn window (68 ticks = 2.83s; ends on non-looping 'sit', zero re-entry!)
                effectiveTrack = LeisureTrackSpec(sheet: track.sheet, frames: Array(0..<17), baseTicks: 4)
            case .scratchEar:
                // Anatomical hind-leg lift + behind-ear rubs + smooth lower + post-scratch head shake (84 ticks = 3.50s)
                effectiveTrack = LeisureTrackSpec(sheet: track.sheet, frames: Array(0..<21), baseTicks: 4)
            default:
                effectiveTrack = track
            }
        } else {
            effectiveTrack = track
        }
        let leisure = LeisureAction(kind: kind, track: effectiveTrack)
        activeAction = .leisure(leisure)
        frameRemainingTime = Double(leisure.frameTicks) * tickPeriod
    }

    private func startLoafRise(now: TimeInterval) {
        guard restingPosture == .loafed else {
            finishAction(now: now)
            return
        }
        loafRestCyclesRemaining = 0
        if reduceMotion() {
            restingPosture = .seated
            finishAction(now: now)
            return
        }
        activeAction = .loafTransition(target: .seated, remaining: Self.loafRiseDuration)
        frameRemainingTime = Self.loafRiseDuration
    }

    private func startQuiet(_ variant: QuietVariant, now: TimeInterval) {
        guard let spec = manifest.quiet,
              manifest.isActionValid(.quiet),
              artworkAvailable(spec.sheet) else {
            startIdleGlance(now: now)
            return
        }
        activeAction = .quiet(variant: variant, index: 0)
        frameRemainingTime = Double(spec.quietTicksPerFrame) * tickPeriod
    }

    private func startIdleGlance(now: TimeInterval) {
        guard let spec = manifest.idle,
              manifest.isActionValid(.idle),
              artworkAvailable(spec.sheet),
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
              artworkAvailable(spec.sheet) else {
            invitationUnavailable = true
            showFeedback("亲近动作暂时不可用，仍可以摸摸或喂食", for: 3, now: now)
            return
        }
        guard let first = relationship.beginInvitation() else { return }
        activeAction = .invitation(InvitationAction(spec: spec))
        showFeedback(first ? "它开始主动找你亲近了，可以轻抚回应" : "它想和你亲近，可以轻抚回应", for: 4, now: now)
    }

    private func finishAction(now: TimeInterval) {
        if restingPosture == .sideRestLeft || restingPosture == .sideRestRight || restingPosture == .curled {
            restingPosture = .seated
        }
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

        case .loafTransition(let target, let remaining):
            let next = remaining - dt
            if next <= 1e-6 {
                restingPosture = target
                finishAction(now: now)
            } else {
                activeAction = .loafTransition(target: target, remaining: next)
                frameRemainingTime = next
            }

        case .loafPetted(let remaining):
            let next = remaining - dt
            if next <= 1e-6 {
                restingPosture = .loafed
                recentCareContext = .petting
                lastCareCompletedAt = now
                hasShownPreSleepCueSinceInteraction = true
                finishAction(now: now)
            } else {
                activeAction = .loafPetted(remaining: next)
                frameRemainingTime = next
            }

        case .sleepPetted(let sleepPosture, let remaining):
            let next = remaining - dt
            if next <= 1e-6 {
                restingPosture = sleepPosture
                if pendingIntent == nil && !reduceMotion() {
                    startLeisure(sleepPosture == .sideRestRight ? .stretchRight : .stretch, now: now)
                } else {
                    finishAction(now: now)
                }
            } else {
                activeAction = .sleepPetted(posture: sleepPosture, remaining: next)
                frameRemainingTime = next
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
                recentCareContext = .wandPlay
                lastCareCompletedAt = now
                hasShownPreSleepCueSinceInteraction = false
                finishAction(now: now)
                showFeedback(succeeded ? "玩耍结束，继续陪着你" : "玩耍结束，想玩时再来", for: 2, now: now)
            } else {
                activeAction = .wand(wand, announcedGrab: announced)
            }

        case .invitation(var inv):
            inv.advance(dt)
            if inv.phase == .finished {
                if inv.responded {
                    recentCareContext = .invitation
                    lastCareCompletedAt = now
                    hasShownPreSleepCueSinceInteraction = false
                }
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
                recentCareContext = .meal
                lastCareCompletedAt = now
                hasShownPreSleepCueSinceInteraction = false
                if pendingIntent == nil && !reduceMotion() {
                    startLeisure(.washFace, now: now)
                } else {
                    finishAction(now: now)
                }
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
                recentCareContext = .petting
                lastCareCompletedAt = now
                hasShownPreSleepCueSinceInteraction = false
                if pettingCount.isMultiple(of: 3) && pendingIntent == nil && !reduceMotion() {
                    startLeisure(.knead, now: now)
                } else {
                    finishAction(now: now)
                }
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
                if pendingIntent == nil && !leisure.returningEarly && !reduceMotion() {
                    switch leisure.kind {
                    case .knead:
                        if !usesSpriteSheets {
                            restingPosture = .loafed
                        }
                        startLeisure(.loaf, now: now)
                        return
                    case .rest, .sideRestLeft, .sideRestRight:
                        startLeisure(leisure.kind == .sideRestRight ? .stretchRight : .stretch, now: now)
                        return
                    default: break
                    }
                }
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

        if restingPosture == .loafed {
            let needsSeatedForPrompt = (!invitationUnavailable && relationship.canInviteToday && now >= invitationDue && now >= feedbackUntil)
                || (manifest.isActionValid(.feeding) && manifest.feeding != nil && relationship.canPromptFeeding(visibleFor: now - visibleSince))
            if needsSeatedForPrompt {
                startLoafRise(now: now)
                return
            }
            if now >= nextIdleAt {
                if loafRestCyclesRemaining > 0 {
                    loafRestCyclesRemaining -= 1
                    nextIdleAt = now + idleDelay()
                } else {
                    startLoafRise(now: now)
                }
            }
            return
        }

        if !invitationUnavailable && relationship.canInviteToday && now >= invitationDue && now >= feedbackUntil {
            startInvitation(now: now)
        } else if now >= nextNuzzleAt && relationship.snapshot().stage != .initial {
            startNuzzle(now: now)
        } else if manifest.isActionValid(.feeding),
                  manifest.feeding != nil,
                  relationship.recordFeedingPrompt(visibleFor: now - visibleSince) {
            if let fSpec = manifest.feeding, artworkAvailable(fSpec.sheet) {
                startExpecting(now: now)
            }
        } else if now >= nextIdleAt {
            let sinceCare = now - lastCareCompletedAt
            if sinceCare >= 55 && unattendedTime >= nextRestAt && !reduceMotion() && now >= feedbackUntil,
               manifest.isActionValid(.leisureRest),
               let track = manifest.leisure[LeisureAction.Kind.rest.rawValue],
               artworkAvailable(track.sheet) {
                hasShownPreSleepCueSinceInteraction = true
                startLeisure(.rest, now: now)
                nextRestAt = unattendedTime + 300
            } else if sinceCare >= 55 && unattendedTime >= nextDrowsyAt && !reduceMotion() && now >= feedbackUntil,
                      manifest.isActionValid(.leisureDrowsy),
                      let track = manifest.leisure[LeisureAction.Kind.drowsy.rawValue],
                      artworkAvailable(track.sheet) {
                hasShownPreSleepCueSinceInteraction = true
                startLeisure(.drowsy, now: now)
                nextDrowsyAt = unattendedTime + 180
            } else {
                dispatchContextualCompanionship(now: now)
            }
        }
    }

    private func dispatchContextualCompanionship(now: TimeInterval) {
        companionshipStep &+= 1
        let sinceCare = now - lastCareCompletedAt

        let rawPool: [(AutonomousChoice, Int)]
        let contextOffset: Double

        if sinceCare < 55.0 && recentCareContext != .none {
            // High arousal right after care/play: zero abrupt deep sleep or yawning; favor calm breathing, scanning, or post-care self-grooming/kneading.
            switch recentCareContext {
            case .wandPlay:
                contextOffset = 0.13
                rawPool = [
                    (.staySeatedQuietly, 34),
                    (.glanceOrLookDown, 20),
                    (.scratchEar, 22),
                    (.tailSway, 14),
                    (.groomPaw, 10)
                ]
            case .petting, .invitation:
                contextOffset = 0.29
                rawPool = [
                    (.staySeatedQuietly, 36),
                    (.kneadIntoLoaf, 28),
                    (.tailSway, 16),
                    (.quietPresenceA, 12),
                    (.glanceOrLookDown, 8)
                ]
            case .meal:
                contextOffset = 0.47
                rawPool = [
                    (.staySeatedQuietly, 40),
                    (.settleLoaf, 24),
                    (.groomPaw, 16),
                    (.lickWash, 10),
                    (.quietPresenceB, 10)
                ]
            case .none:
                contextOffset = 0.0
                rawPool = [(.staySeatedQuietly, 100)]
            }
        } else if unattendedTime < 85.0 {
            // Calm daytime companionship: peaceful seated/loafed presence is the dominant norm; zero abrupt lateral deep sleep.
            contextOffset = 0.07
            rawPool = [
                (.staySeatedQuietly, 30),
                (.settleLoaf, 20),
                (.glanceOrLookDown, 12),
                (.tailSway, 10),
                (.quietPresenceA, 8),
                (.kneadIntoLoaf, 8),
                (.groomPaw, 6),
                (.scratchEar, 6)
            ]
        } else if unattendedTime < 155.0 {
            // Progressive wind-down: pre-sleep cues (yawn / loaf / drowsy) precede lateral sleep.
            contextOffset = 0.37
            if !hasShownPreSleepCueSinceInteraction && unattendedTime < 125.0 {
                rawPool = [
                    (.staySeatedQuietly, 30),
                    (.singleYawn, 26),
                    (.settleLoaf, 22),
                    (.quietPresenceB, 12),
                    (.postureShift, 10)
                ]
            } else {
                rawPool = [
                    (.staySeatedQuietly, 26),
                    (.lateralSleep, 22),
                    (.settleLoaf, 14),
                    (.seatedStretch, 16),
                    (.scratchEar, 12),
                    (.singleYawn, 10)
                ]
            }
        } else {
            // Long undisturbed rest: peaceful seated/loafed breathing alternates naturally with naps, stretches & occasional ear-scratch.
            contextOffset = 0.61
            rawPool = [
                (.staySeatedQuietly, 26),
                (.lateralSleep, 22),
                (.settleLoaf, 14),
                (.seatedStretch, 16),
                (.scratchEar, 12),
                (.singleYawn, 10)
            ]
        }

        let filtered = rawPool.filter { choice, _ in
            choice == .staySeatedQuietly || choice != lastAutonomousChoice
        }
        let pool = filtered.isEmpty ? rawPool : filtered
        let totalWeight = max(1, pool.reduce(0) { $0 + $1.1 })
        let u = (Double(companionshipStep) * 0.6180339887498949 + contextOffset).truncatingRemainder(dividingBy: 1.0)
        let targetTicket = min(totalWeight - 1, Int(u * Double(totalWeight)))

        var chosen = pool[0].0
        var acc = 0
        for (candidate, weight) in pool {
            acc += weight
            if targetTicket < acc {
                chosen = candidate
                break
            }
        }

        lastAutonomousChoice = chosen
        switch chosen {
        case .staySeatedQuietly:
            nextIdleAt = now + idleDelay()
        case .quietPresenceA:
            startQuiet(.a, now: now)
        case .quietPresenceB:
            startQuiet(.b, now: now)
        case .glanceOrLookDown:
            if nextGlanceIsDown {
                startLeisure(.lookDown, now: now)
            } else {
                startIdleGlance(now: now)
            }
            nextGlanceIsDown.toggle()
        case .tailSway:
            startLeisure(.tail, now: now)
        case .postureShift:
            startLeisure(.shift, now: now)
        case .groomPaw:
            startLeisure(.groom, now: now)
        case .lickWash:
            startLick(now: now)
        case .scratchEar:
            startLeisure(.scratchEar, now: now)
        case .kneadIntoLoaf:
            hasShownPreSleepCueSinceInteraction = true
            startLeisure(.knead, now: now)
        case .settleLoaf:
            hasShownPreSleepCueSinceInteraction = true
            startLeisure(.loaf, now: now)
        case .singleYawn:
            hasShownPreSleepCueSinceInteraction = true
            startLeisure(.yawn, now: now)
        case .seatedStretch:
            startLeisure(.stretch, now: now)
        case .lateralSleep:
            hasShownPreSleepCueSinceInteraction = true
            startLeisure(nextSideRestFacesLeft ? .sideRestLeft : .sideRestRight, now: now)
            nextSideRestFacesLeft.toggle()
        }
    }

    private func updateBreathing(dt: TimeInterval) {
        guard restingPosture == .seated else { return }
        guard case .idle(let frameIndex, false, let currentBreath) = activeAction else { return }
        guard pendingIntent == nil,
              !reduceMotion(),
              let quietSpec = manifest.quiet,
              manifest.isActionValid(.quiet),
              artworkAvailable(quietSpec.sheet),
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

    /// The Rive file embeds its own drawings. Only the sprite renderer needs to decode PNG atlases.
    private func artworkAvailable(_ sheet: SheetID) -> Bool {
        usesSpriteSheets ? atlasManager.isAvailable(sheet) : manifest.sheetSpec(for: sheet) != nil
    }

    public func setUsesSpriteSheets(_ required: Bool) {
        guard required != usesSpriteSheets else { return }
        usesSpriteSheets = required
        if required {
            atlasManager.preloadResidentSheets()
            let sheets = activeSpriteSheets()
            if !sheets.allSatisfy(atlasManager.isAvailable) {
                restingPosture = .seated
                loafRestCyclesRemaining = 0
                finishAction(now: monotonicClock.now())
            }
            syncActiveSheets()
        } else {
            atlasManager.setActiveSheets([])
            _ = atlasManager.evictAllNonActiveOnDemand()
        }
    }

    private func syncActiveSheets() {
        if usesSpriteSheets { atlasManager.setActiveSheets(activeSpriteSheets()) }
    }

    private func activeSpriteSheets() -> Set<SheetID> {
        var active: Set<SheetID> = []
        switch activeAction {
        case .idle, .breathReturn, .bounce, .quiet:
            if restingPosture == .loafed, let restTrack = manifest.leisure[LeisureAction.Kind.rest.rawValue] {
                active.insert(restTrack.sheet)
            }
        case .loafTransition, .loafPetted, .sleepPetted:
            if let restTrack = manifest.leisure[LeisureAction.Kind.rest.rawValue] {
                active.insert(restTrack.sheet)
            }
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
        return active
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
        var posture = restingPosture
        var mealPhase: FeedingVisualPhase = .none
        var wandPhase: WandVisualPhase = .none
        var invitePhase: InvitationVisualPhase = .none
        var foodLevel: Double = 100
        var isWandGrabbing = false
        var wandLookX: Double? = nil
        var wandLookY: Double? = nil

        switch activeAction {
        case .idle, .breathReturn, .bounce, .quiet:
            action = restingPosture == .loafed ? .loaf : .idle
        case .loafTransition(let target, _):
            posture = target
            action = target == .loafed ? .loaf : .idle
        case .loafPetted:
            posture = .loafed
            action = .petted
        case .sleepPetted(let sleepPosture, _):
            posture = sleepPosture
            action = .petted
        case .petted:
            posture = .seated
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

                    let dipLeadTicks = min(14, max(4, spec.cycleCount / 5))
                    let firstDipStart = max(1, spec.entryCount - dipLeadTicks)
                    let regularBitesEnd = spec.entryCount + max(0, spec.bites - 1) * spec.cycleCount
                    let allBitesEnd = regularBitesEnd + spec.lastBiteCount
                    let leaveBowlStart = max(allBitesEnd, portions.count - 42)

                    if clampedIndex < firstDipStart {
                        mealPhase = .approachingAndSniffing
                        posture = .standing
                    } else if clampedIndex < spec.entryCount {
                        mealPhase = .dippingToPickUp
                        posture = .standing
                    } else if clampedIndex < regularBitesEnd {
                        let biteOffset = (clampedIndex - spec.entryCount) % max(1, spec.cycleCount)
                        let nextDipOffset = max(spec.consumedPhase + 1, spec.cycleCount - dipLeadTicks)
                        if biteOffset < spec.consumedPhase || biteOffset >= nextDipOffset {
                            mealPhase = .dippingToPickUp
                        } else {
                            mealPhase = .liftingAndChewing
                        }
                        posture = .standing
                    } else if clampedIndex < allBitesEnd {
                        let lastOffset = clampedIndex - regularBitesEnd
                        mealPhase = lastOffset < spec.consumedPhase ? .dippingToPickUp : .finishingLastChew
                        posture = .standing
                    } else if clampedIndex < leaveBowlStart {
                        mealPhase = .finishingLastChew
                        posture = .standing
                    } else {
                        mealPhase = .leavingBowl
                        posture = .seated
                    }
                }
            }
        case .invitation(let inv):
            action = .invitation
            invitePhase = inv.visualPhase
        case .wand(let wand, _):
            action = wand.visualAction
            wandPhase = wand.wandVisualPhase
            if wandPhase != .none || action == .stalk || action == .missedPounce {
                posture = .crouched
            }
            isWandGrabbing = wand.phase == .grabbing || wand.phase == .satisfied || wand.pawExtension > 0
            let area = wand.area
            if area.width > 0, area.height > 0 {
                let pt = wand.lookTarget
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
            case .stretchRight: action = .stretchRight
            case .groom: action = .groom
            case .rest: action = .rest
            case .drowsy: action = .drowsy
            case .loaf: action = .loaf
            case .washFace: action = .washFace
            case .scratchEar: action = .scratchEar
            case .knead: action = .knead
            case .sideRestLeft: action = .sideRestLeft
            case .sideRestRight: action = .sideRestRight
            }
        }

        return PetAnimationState(
            action: action,
            posture: posture,
            mealPhase: mealPhase,
            wandPhase: wandPhase,
            invitePhase: invitePhase,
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
                canvasStyle: usesSpriteSheets ? .invitation : .standard,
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

        case .loafTransition(let target, let remaining):
            if let track = manifest.leisure[LeisureAction.Kind.rest.rawValue], !track.frames.isEmpty {
                let mid = min(track.earlyReturnMaxIndex ?? (track.frames.count / 2), track.frames.count - 1)
                if target == .loafed {
                    let p = max(0, min(1, 1.0 - remaining / max(0.01, Self.loafLoweringDuration)))
                    let idx = min(mid, Int((p * Double(mid)).rounded()))
                    return RenderCommand(sheet: track.sheet, poseIndex: track.frames[idx])
                } else {
                    let p = max(0, min(1, 1.0 - remaining / max(0.01, Self.loafRiseDuration)))
                    let span = max(0, track.frames.count - 1 - mid)
                    let idx = min(track.frames.count - 1, mid + Int((p * Double(span)).rounded()))
                    return RenderCommand(sheet: track.sheet, poseIndex: track.frames[idx])
                }
            }
            return RenderCommand(sheet: .idle, poseIndex: 0)

        case .loafPetted, .sleepPetted:
            if let track = manifest.leisure[LeisureAction.Kind.rest.rawValue], !track.frames.isEmpty {
                let mid = min(track.earlyReturnMaxIndex ?? (track.frames.count / 2), track.frames.count - 1)
                return RenderCommand(sheet: track.sheet, poseIndex: track.frames[mid])
            }
            return RenderCommand(sheet: .idle, poseIndex: 0)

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
            let duration: TimeInterval = restingPosture == .loafed ? 0.55 : 0.7
            let amp: Double = restingPosture == .loafed ? 2.5 : 6.0
            let remaining = until - now
            let offset: CGFloat = (remaining > 0 && remaining < duration)
                ? CGFloat(amp * sin(.pi * remaining / duration))
                : 0
            if restingPosture == .loafed,
               let track = manifest.leisure[LeisureAction.Kind.rest.rawValue],
               !track.frames.isEmpty {
                let mid = min(track.earlyReturnMaxIndex ?? (track.frames.count / 2), track.frames.count - 1)
                return RenderCommand(sheet: track.sheet, poseIndex: track.frames[mid], bounceOffset: offset)
            }
            return RenderCommand(sheet: .idle, poseIndex: 0, bounceOffset: offset)

        case .idle(let frameIndex, let playing, let breathingFrame):
            if restingPosture == .loafed,
               let track = manifest.leisure[LeisureAction.Kind.rest.rawValue],
               !track.frames.isEmpty {
                let mid = min(track.earlyReturnMaxIndex ?? (track.frames.count / 2), track.frames.count - 1)
                return RenderCommand(sheet: track.sheet, poseIndex: track.frames[mid])
            }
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
        case .wand(let wand, _) where !usesSpriteSheets && !reduceMotion() &&
            (wand.phase == .grabbing || wand.phase == .returning):
            // The feather and reaching paw share a continuous trajectory in the Rive view.
            nextDelay = min(nextDelay, 1.0 / 60.0)
        case .wand, .invitation, .bounce, .breathReturn:
            consider(tickPeriod)
        case .idle(_, true, _), .quiet, .leisure, .loafTransition, .loafPetted, .sleepPetted, .expecting, .feeding, .petted, .nuzzle, .lick:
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
