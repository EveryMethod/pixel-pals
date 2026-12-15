import Foundation
import CoreGraphics
import Testing
@testable import PixelPalsCore

@Suite("Rive Semantic Animation State Projections")
struct RiveAnimationStateTests {
    private func makeCoordinator(
        usesSpriteSheets: Bool = true,
        backend: FakeAtlasBackend = FakeAtlasBackend(),
        wallClock: FakeWallClock? = nil,
        idleSeconds: TimeInterval = 10
    ) -> (PetBehaviorCoordinator, FakeMonotonicClock, UserDefaults, String) {
        let (defaults, suite) = makeIsolatedDefaults()
        let mono = FakeMonotonicClock(start: 100)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let wall = wallClock ?? FakeWallClock(start: calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))!)

        let atlasManager = AtlasCacheManager(
            manifest: .builtInDefault,
            backend: backend,
            clock: mono,
            idleEvictionSeconds: 30
        )
        let relationship = PetRelationship(
            defaults: defaults,
            calendar: calendar,
            now: { wall.now() },
            elapsed: { mono.now() }
        )
        _ = relationship.consumeFeedingGuide()

        let coordinator = PetBehaviorCoordinator(
            relationship: relationship,
            atlasManager: atlasManager,
            manifest: .builtInDefault,
            usesSpriteSheets: usesSpriteSheets,
            monotonicClock: mono,
            idleDelay: { idleSeconds },
            nuzzleDelay: { 180 },
            invitationDelay: { 1800 },
            reduceMotion: { false }
        )
        return (coordinator, mono, defaults, suite)
    }

    private func advance(
        _ coordinator: PetBehaviorCoordinator,
        mono: FakeMonotonicClock,
        by seconds: TimeInterval,
        step: TimeInterval = 1.0 / 24.0
    ) -> CoordinatorStepResult {
        var remaining = seconds
        var last = coordinator.currentStep()
        while remaining > 1e-9 {
            let dt = min(remaining, step)
            mono.advance(by: dt)
            last = coordinator.tick()
            remaining -= dt
        }
        return last
    }

    @Test("Rive care actions do not decode sprites, and hot fallback still validates the active art")
    func rendererSpecificArtwork() {
        let backend = FakeAtlasBackend()
        backend.failSheets.insert(.feeding)
        let (cat, clock, defaults, suite) = makeCoordinator(usesSpriteSheets: false, backend: backend)
        defer { defaults.removePersistentDomain(forName: suite) }
        _ = advance(cat, mono: clock, by: 4)
        cat.requestFeeding()
        #expect(advance(cat, mono: clock, by: 1).renderCommand.animationState.action == .feeding)
        #expect(backend.loadCalls.isEmpty)
        cat.setUsesSpriteSheets(true)
        #expect(cat.currentStep().renderCommand.animationState.action == .idle)
        #expect(backend.loadCalls[.feeding] != nil)
        #expect(cat.relationship.snapshot().canFeed)
        cat.setUsesSpriteSheets(false)
        cat.requestFeeding()
        #expect(advance(cat, mono: clock, by: 1).renderCommand.animationState.action == .feeding)
    }

    @Test("Idle state maps to semantic .idle with initial mood")
    func idleMapsToSemanticIdle() {
        let (coordinator, _, defaults, suite) = makeCoordinator()
        defer { defaults.removePersistentDomain(forName: suite) }

        let step = coordinator.currentStep(forcePublish: true)
        let anim = step.renderCommand.animationState
        #expect(anim.action == .idle)
        #expect(anim.mood == 35)
        #expect(anim.foodLevel == 100)
        #expect(anim.bounceCount == 0)
        #expect(anim.petStrokeCount == 0)
        #expect(anim.wandLookX == nil)
        #expect(anim.wandLookY == nil)
    }

    @Test("Petting emits .petted and increments petStrokeCount trigger")
    func pettingEmitsSemanticPettedAndTrigger() {
        let (coordinator, _, defaults, suite) = makeCoordinator()
        defer { defaults.removePersistentDomain(forName: suite) }

        let step = coordinator.handlePet()
        let anim = step.renderCommand.animationState
        #expect(anim.action == .petted)
        #expect(anim.petStrokeCount == 1)
    }

    @Test("Short tap on cat increments bounceCount trigger")
    func shortTapIncrementsBounceTrigger() {
        let (coordinator, mono, defaults, suite) = makeCoordinator()
        defer { defaults.removePersistentDomain(forName: suite) }

        // Finish startup idle glance first so tap executes cleanly
        _ = advance(coordinator, mono: mono, by: 4.0)

        let p = CGPoint(x: 90, y: 70)
        _ = coordinator.handleMouseDown(at: p, isOnCat: true)
        mono.advance(by: 0.1)
        _ = coordinator.handleMouseUp(at: p, isOnCat: true)
        let step = advance(coordinator, mono: mono, by: 1.0)

        #expect(step.renderCommand.animationState.action == .idle)
        #expect(step.renderCommand.animationState.bounceCount == 1)
    }

    @Test("Feeding projects .feeding and depletes foodLevel over time")
    func feedingDepletesFoodLevel() {
        let (coordinator, mono, defaults, suite) = makeCoordinator()
        defer { defaults.removePersistentDomain(forName: suite) }

        _ = advance(coordinator, mono: mono, by: 4.0)
        _ = coordinator.requestFeeding()
        let started = advance(coordinator, mono: mono, by: 1.0)
        #expect(started.renderCommand.animationState.action == .feeding)
        #expect(started.renderCommand.animationState.foodLevel == 100)

        var minFoodLevel = 100.0
        for _ in 0..<900 {
            mono.advance(by: 1.0 / 24.0)
            let step = coordinator.tick()
            if step.renderCommand.animationState.action == .feeding {
                minFoodLevel = min(minFoodLevel, step.renderCommand.animationState.foodLevel)
            }
        }
        #expect(minFoodLevel < 50)
    }

    @Test("Wand play maps to .play with normalized lookX/lookY in -100...100")
    func wandPlayMapsNormalizedLookCoordinates() {
        let (coordinator, mono, defaults, suite) = makeCoordinator()
        defer { defaults.removePersistentDomain(forName: suite) }

        _ = advance(coordinator, mono: mono, by: 4.0)
        _ = coordinator.requestPlay()
        let playStart = advance(coordinator, mono: mono, by: 1.0)
        #expect(playStart.renderCommand.animationState.action == .play)
        #expect(playStart.renderCommand.animationState.wandLookX != nil)
        #expect(playStart.renderCommand.animationState.wandLookY != nil)

        // Move wand to top-left corner of play area (areaX: 18, areaY: 8, width: 144, height: 112 -> maxY = 120)
        let movedLeftTop = coordinator.moveWand(to: CGPoint(x: 18, y: 120))
        let animLT = movedLeftTop.renderCommand.animationState
        #expect(animLT.wandLookX == -100)
        #expect(animLT.wandLookY == -100)

        // Move wand to bottom-right corner (x = 162, y = 8)
        let movedRightBottom = coordinator.moveWand(to: CGPoint(x: 162, y: 8))
        let animRB = movedRightBottom.renderCommand.animationState
        #expect(animRB.wandLookX == 100)
        #expect(animRB.wandLookY == 100)
    }

    @Test("Meals, naps, kneading and both resting sides form interruptible everyday sequences")
    func everydaySequences() {
        let (cat, clock, defaults, suite) = makeCoordinator()
        defer { defaults.removePersistentDomain(forName: suite) }

        func until(_ goal: SemanticPetAction, within seconds: Double) -> Bool {
            let deadline = clock.now() + seconds
            var step = cat.currentStep()
            while clock.now() < deadline {
                if step.renderCommand.animationState.action == goal { return true }
                guard case .after(let delay) = step.scheduleDirective else { return false }
                clock.advance(by: min(max(delay, 1.0 / 60), deadline - clock.now()))
                step = cat.tick()
            }
            return step.renderCommand.animationState.action == goal
        }

        cat.requestFeeding()
        #expect(until(.feeding, within: 10))
        #expect(until(.washFace, within: 120))
        #expect(cat.handlePet().renderCommand.animationState.action == .petted)
        #expect(until(.knead, within: 160))
        #expect(until(.loaf, within: 5))
        #expect(cat.requestPlay().renderCommand.animationState.action == .play)
        cat.endPlay()
        #expect(until(.scratchEar, within: 140))
        #expect(until(.sideRestLeft, within: 300))
        #expect(until(.stretch, within: 40))
        #expect(until(.sideRestRight, within: 800))
        #expect(until(.stretchRight, within: 40))
    }

    @Test("A toy flick made of small pointer events leaves the cat looking at the old spot")
    func stalkingAndMissingTheWand() {
        var wand = WandAction()
        let oldSpot = CGPoint(x: 65, y: 70)
        wand.move(to: oldSpot)
        wand.advance(0.3)
        #expect(wand.visualAction == .stalk)
        for offset in stride(from: 4, through: 32, by: 4) {
            wand.move(to: CGPoint(x: oldSpot.x + CGFloat(offset), y: oldSpot.y))
            wand.advance(0.015)
        }
        #expect(wand.visualAction == .missedPounce)
        #expect(wand.lookTarget == oldSpot)
        #expect(wand.displayTarget != oldSpot)
        #expect(!wand.succeeded)
        wand.advance(1)
        #expect(wand.lookTarget == wand.displayTarget)
        wand.cancel()
        #expect(wand.visualAction == .play)
    }

    @Test("High-frequency movement never credits dwell time to a newly reached toy")
    func continuousWandMovement() {
        let (cat, clock, defaults, suite) = makeCoordinator()
        defer { defaults.removePersistentDomain(forName: suite) }
        _ = advance(cat, mono: clock, by: 4)
        cat.requestPlay()
        #expect(advance(cat, mono: clock, by: 1).renderCommand.isPlayFocused)
        cat.moveWand(to: CGPoint(x: 48, y: 70))
        for i in 0..<120 {
            clock.advance(by: 1.0 / 120)
            cat.moveWand(to: CGPoint(x: i.isMultiple(of: 2) ? 50 : 130, y: 20))
        }
        #expect(cat.tick().renderCommand.animationState.action == .play)
        #expect(cat.currentStep().renderCommand.wandState?.phase == .playing)
        _ = advance(cat, mono: clock, by: 2.1)
        #expect(cat.currentStep().renderCommand.wandState?.succeeded == true)
    }

    @Test("Hover state is reflected in animationState.isHovering")
    func hoverStatePropagates() {
        let (coordinator, _, defaults, suite) = makeCoordinator()
        defer { defaults.removePersistentDomain(forName: suite) }

        let hovered = coordinator.handleHoverChanged(isHovering: true)
        #expect(hovered.renderCommand.animationState.isHovering == true)

        let unhovered = coordinator.handleHoverChanged(isHovering: false)
        #expect(unhovered.renderCommand.animationState.isHovering == false)
    }

    @Test("Loafing retains .loafed posture, and in-place tap or petting never pops the cat back to .seated")
    func loafPostureRetentionAndInPlaceTouch() {
        let (cat, clock, defaults, suite) = makeCoordinator(usesSpriteSheets: false)
        defer { defaults.removePersistentDomain(forName: suite) }

        // Finish startup idle glance in seated posture.
        let initial = advance(cat, mono: clock, by: 4.0)
        #expect(initial.renderCommand.animationState.posture == .seated)
        #expect(initial.renderCommand.animationState.action == .idle)

        // Three seated pettings lead into knead -> loaf.
        for _ in 0..<3 {
            _ = cat.handlePet()
            _ = advance(cat, mono: clock, by: 4.2)
        }
        // Advance through knead until loaf begins.
        var enteredLoaf = false
        for _ in 0..<180 {
            if cat.currentStep().renderCommand.animationState.action == .loaf {
                enteredLoaf = true
                break
            }
            _ = advance(cat, mono: clock, by: 0.1)
        }
        #expect(enteredLoaf)
        #expect(cat.relationship.snapshot().intimacyDays == 1)

        // After lowering completes (~1.3s) and across quiet companionship (+10s), posture remains .loafed.
        let settled = advance(cat, mono: clock, by: 2.0)
        #expect(settled.renderCommand.animationState.posture == .loafed)
        #expect(settled.renderCommand.animationState.action == .loaf)

        let stillLoafed = advance(cat, mono: clock, by: 8.0)
        #expect(stillLoafed.renderCommand.animationState.posture == .loafed)
        #expect(stillLoafed.renderCommand.animationState.action == .loaf)

        // Short tap while loafed triggers restrained bounce micro-feedback in place without popping up.
        let beforeBounce = stillLoafed.renderCommand.animationState.bounceCount
        let pt = CGPoint(x: 90, y: 48)
        _ = cat.handleMouseDown(at: pt, isOnCat: true)
        clock.advance(by: 0.08)
        _ = cat.handleMouseUp(at: pt, isOnCat: true)
        let tapped = advance(cat, mono: clock, by: 0.2)
        #expect(tapped.renderCommand.animationState.bounceCount == beforeBounce + 1)
        #expect(tapped.renderCommand.animationState.posture == .loafed)
        #expect(tapped.renderCommand.animationState.action == .loaf)

        // Petting while loafed responds in place (.petted + .loafed) and returns to steady .loaf afterward.
        let beforeStrokes = tapped.renderCommand.animationState.petStrokeCount
        let petStep = cat.handlePet()
        #expect(petStep.renderCommand.animationState.petStrokeCount == beforeStrokes + 1)
        #expect(petStep.renderCommand.animationState.posture == .loafed)
        #expect(petStep.renderCommand.animationState.action == .petted)

        let afterLoafPet = advance(cat, mono: clock, by: 2.6)
        #expect(afterLoafPet.renderCommand.animationState.posture == .loafed)
        #expect(afterLoafPet.renderCommand.animationState.action == .loaf)
        #expect(cat.relationship.snapshot().intimacyDays == 1)
    }

    @Test("Mid-lowering and mid-rising touches give instant ear/head feedback, settle forward without rewinding, and count daily care once")
    func loafAutonomousRiseAndMidTransitionTouch() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let wall = FakeWallClock(start: calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))!)
        let (cat, clock, defaults, suite) = makeCoordinator(usesSpriteSheets: true, wallClock: wall)
        defer { defaults.removePersistentDomain(forName: suite) }

        // Advance naturally until autonomous idle schedule enters .loaf (slot 8) without prior petting today!
        var startedLowering = false
        for _ in 0..<2500 {
            if cat.currentStep().renderCommand.animationState.action == .loaf {
                startedLowering = true
                break
            }
            _ = advance(cat, mono: clock, by: 0.1)
        }
        #expect(startedLowering)
        #expect(cat.relationship.snapshot().intimacyDays == 0)

        // 0.45s into lowering (< 1.20s): user pets the cat mid-descent!
        _ = advance(cat, mono: clock, by: 0.45)
        let strokeBeforeDescentPet = cat.currentStep().renderCommand.animationState.petStrokeCount
        let midDescentPet = cat.handlePet()
        #expect(midDescentPet.renderCommand.animationState.petStrokeCount == strokeBeforeDescentPet + 1)
        #expect(midDescentPet.renderCommand.animationState.posture == .loafed)
        #expect(midDescentPet.renderCommand.animationState.action == .petted)
        #expect(cat.relationship.snapshot().intimacyDays == 1)

        // Complete forward descent + loaf petted window -> lands and stays in steady .loafed, care still 1.
        let settledLoaf = advance(cat, mono: clock, by: 3.2)
        #expect(settledLoaf.renderCommand.animationState.posture == .loafed)
        #expect(settledLoaf.renderCommand.animationState.action == .loaf)
        #expect(cat.relationship.snapshot().intimacyDays == 1)

        // Advance to next calendar day while resting undisturbed in .loafed until autonomous rise begins.
        wall.current = wall.current.addingTimeInterval(86400)
        var startedRising = false
        for _ in 0..<450 {
            let anim = cat.currentStep().renderCommand.animationState
            if anim.posture == .seated && anim.action == .idle {
                startedRising = true
                break
            }
            _ = advance(cat, mono: clock, by: 0.1)
        }
        #expect(startedRising)

        // 0.40s into autonomous rise (< 1.20s): user pets the cat mid-ascent!
        _ = advance(cat, mono: clock, by: 0.40)
        let strokeBeforeAscentPet = cat.currentStep().renderCommand.animationState.petStrokeCount
        let midAscentPet = cat.handlePet()
        #expect(midAscentPet.renderCommand.animationState.petStrokeCount == strokeBeforeAscentPet + 1)
        #expect(midAscentPet.renderCommand.animationState.posture == .seated)
        #expect(midAscentPet.renderCommand.animationState.action == .petted)
        #expect(cat.relationship.snapshot().intimacyDays == 2)

        // Complete forward rise + seated petted window -> lands and stays in .seated, care settled once for day 2.
        let settledSeated = advance(cat, mono: clock, by: 4.5)
        #expect(settledSeated.renderCommand.animationState.posture == .seated)
        #expect(settledSeated.renderCommand.animationState.action == .idle)
        #expect(cat.relationship.snapshot().intimacyDays == 2)
    }

    @Test("Feeding synchronizes every foodLevel drop 1-to-1 with bite-pickup lift, never dips into an empty bowl, transitions to post-meal washFace, and settles satiety once")
    func synchronizedMealPhasesZeroEmptyBowlAndPostMealWash() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let wall = FakeWallClock(start: calendar.date(from: DateComponents(year: 2026, month: 6, day: 2, hour: 9))!)
        let (cat, clock, defaults, suite) = makeCoordinator(usesSpriteSheets: false, wallClock: wall)
        defer { defaults.removePersistentDomain(forName: suite) }

        // Put cat into steady .loafed first to verify feeding can also start cleanly from loaf posture.
        _ = advance(cat, mono: clock, by: 4.0)
        for _ in 0..<2500 {
            if cat.currentStep().renderCommand.animationState.action == .loaf {
                break
            }
            _ = advance(cat, mono: clock, by: 0.1)
        }
        _ = advance(cat, mono: clock, by: 1.5)
        #expect(cat.currentStep().renderCommand.animationState.posture == .loafed)

        // Start meal!
        let req = cat.requestFeeding()
        #expect(req.renderCommand.animationState.action == .feeding)
        #expect(req.renderCommand.animationState.mealPhase == .approachingAndSniffing)
        #expect(req.renderCommand.animationState.foodLevel == 100.0)

        // Duplicate feeding requests mid-meal must not stack or credit care prematurely.
        _ = cat.requestFeeding()
        #expect(cat.relationship.snapshot().intimacyDays == 0)

        var prevState = req.renderCommand.animationState
        var dropEvents: [(fromLevel: Double, toLevel: Double, prevPhase: FeedingVisualPhase, curPhase: FeedingVisualPhase)] = []
        var dippedWhileEmpty = false
        var sawLeavingBowl = false
        var enteredPostMealWash = false

        for _ in 0..<1350 {
            clock.advance(by: 1.0 / 24.0)
            let cur = cat.tick().renderCommand.animationState

            if cur.action == .feeding {
                if cur.foodLevel < prevState.foodLevel - 1e-6 {
                    dropEvents.append((prevState.foodLevel, cur.foodLevel, prevState.mealPhase, cur.mealPhase))
                }
                if cur.foodLevel <= 1e-6 && cur.mealPhase == .dippingToPickUp {
                    dippedWhileEmpty = true
                }
                if cur.mealPhase == .leavingBowl {
                    sawLeavingBowl = true
                    #expect(cur.posture == .seated)
                }
            } else if cur.action == .washFace {
                enteredPostMealWash = true
                #expect(cur.posture == .seated)
                #expect(cur.mealPhase == .none)
                break
            }
            prevState = cur
        }

        // 1. Exactly 15 kibble deductions, each strictly at dippingToPickUp -> liftingAndChewing (bites 1..14) or finishingLastChew (bite 15)!
        #expect(dropEvents.count == 15)
        for (idx, ev) in dropEvents.enumerated() {
            #expect(ev.prevPhase == .dippingToPickUp)
            if idx < 14 {
                #expect(ev.curPhase == .liftingAndChewing)
            } else {
                #expect(ev.curPhase == .finishingLastChew)
                #expect(ev.toLevel == 0.0)
            }
        }

        // 2. Zero empty-bowl head-burying, clean leaving-bowl return, seamless post-meal washFace, and single satiety settlement!
        #expect(!dippedWhileEmpty)
        #expect(sawLeavingBowl)
        #expect(enteredPostMealWash)
        #expect(cat.relationship.snapshot().intimacyDays == 1)
        #expect(!cat.relationship.snapshot().canFeed)

        // Post-meal washFace returns cleanly to seated idle afterward; 4h satiety blocks immediate re-feed.
        let afterWash = advance(cat, mono: clock, by: 6.0)
        #expect(afterWash.renderCommand.animationState.action == .idle)
        #expect(afterWash.renderCommand.animationState.posture == .seated)
        _ = cat.requestFeeding()
        #expect(cat.currentStep().renderCommand.animationState.action != .feeding)
        #expect(cat.relationship.snapshot().intimacyDays == 1)
    }

    @Test("Hiding or sleeping mid-meal aborts cleanly without crediting satiety or care")
    func midMealHideAbortsWithoutSatietyCredit() {
        let (cat, clock, defaults, suite) = makeCoordinator(usesSpriteSheets: false)
        defer { defaults.removePersistentDomain(forName: suite) }

        _ = advance(cat, mono: clock, by: 4.0)
        _ = cat.requestFeeding()
        _ = advance(cat, mono: clock, by: 10.0)
        #expect(cat.currentStep().renderCommand.animationState.action == .feeding)
        #expect(cat.currentStep().renderCommand.animationState.foodLevel < 90.0)

        _ = cat.setVisible(false)
        #expect(cat.relationship.snapshot().intimacyDays == 0)
        #expect(cat.relationship.snapshot().canFeed)

        _ = cat.setVisible(true)
        let resumed = advance(cat, mono: clock, by: 2.0)
        #expect(resumed.renderCommand.animationState.action != .feeding)
        #expect(resumed.renderCommand.animationState.mealPhase == .none)
    }

    @Test("Seated stretch, left lateral sleep, right lateral sleep, and curled sleep keep distinct physical postures and dual waking vs direct stretch paths")
    func distinctSleepPosturesAndDualPathStretches() {
        let (cat, clock, defaults, suite) = makeCoordinator(usesSpriteSheets: false)
        defer { defaults.removePersistentDomain(forName: suite) }

        _ = advance(cat, mono: clock, by: 4.0)

        func advanceUntil(_ predicate: (PetAnimationState) -> Bool, maxSeconds: Double = 900) -> PetAnimationState {
            let deadline = clock.now() + maxSeconds
            var cur = cat.currentStep().renderCommand.animationState
            while clock.now() < deadline && !predicate(cur) {
                clock.advance(by: 1.0 / 12.0)
                cur = cat.tick().renderCommand.animationState
            }
            #expect(predicate(cur))
            return cur
        }

        // 1. Left lateral sleep (.sideRestLeft) retains .sideRestLeft posture across sleep AND its waking .stretch!
        let leftSleep = advanceUntil({ $0.action == .sideRestLeft })
        #expect(leftSleep.posture == .sideRestLeft)
        let leftWake = advanceUntil({ $0.action == .stretch }, maxSeconds: 45)
        #expect(leftWake.posture == .sideRestLeft)
        let afterLeftWake = advanceUntil({ $0.action == .idle }, maxSeconds: 15)
        #expect(afterLeftWake.posture == .seated)

        // 2. Direct seated autonomous stretch (.stretch from .seated) projects posture == .seated (never borrowing .sideRestLeft / .curled!)
        let directStretch = advanceUntil({ $0.action == .stretch && $0.posture == .seated }, maxSeconds: 300)
        #expect(directStretch.posture == .seated)
        let afterDirect = advanceUntil({ $0.action == .idle }, maxSeconds: 15)
        #expect(afterDirect.posture == .seated)

        // 3. Right lateral sleep (.sideRestRight) retains .sideRestRight posture and wakes via .stretchRight!
        let rightSleep = advanceUntil({ $0.action == .sideRestRight }, maxSeconds: 900)
        #expect(rightSleep.posture == .sideRestRight)
        let rightWake = advanceUntil({ $0.action == .stretchRight }, maxSeconds: 45)
        #expect(rightWake.posture == .sideRestRight)
        let afterRightWake = advanceUntil({ $0.action == .idle }, maxSeconds: 15)
        #expect(afterRightWake.posture == .seated)

        // 4. Unattended curled rest (.rest after 300s unattended) projects distinct .curled posture and wakes via .stretch(.curled)!
        let curledSleep = advanceUntil({ $0.action == .rest }, maxSeconds: 400)
        #expect(curledSleep.posture == .curled)
        let curledWake = advanceUntil({ $0.action == .stretch }, maxSeconds: 45)
        #expect(curledWake.posture == .curled)
        let afterCurledWake = advanceUntil({ $0.action == .idle }, maxSeconds: 15)
        #expect(afterCurledWake.posture == .seated)
    }

    @Test("Petting while sleeping responds in place without snapping to seated, and mid-stretch interaction finishes forward without rewinding")
    func sleepInPlacePettingAndMidStretchForwardCompletion() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let wall = FakeWallClock(start: calendar.date(from: DateComponents(year: 2026, month: 6, day: 3, hour: 9))!)
        let (cat, clock, defaults, suite) = makeCoordinator(usesSpriteSheets: false, wallClock: wall)
        defer { defaults.removePersistentDomain(forName: suite) }

        _ = advance(cat, mono: clock, by: 4.0)
        while cat.currentStep().renderCommand.animationState.action != .sideRestLeft {
            clock.advance(by: 0.1)
            _ = cat.tick()
        }
        _ = advance(cat, mono: clock, by: 1.5)
        #expect(cat.currentStep().renderCommand.animationState.posture == .sideRestLeft)

        // 1. Pet while sleeping in .sideRestLeft -> stays in .sideRestLeft posture (no 0ms snap to .seated!), fires petStroke, credits daily care once!
        let beforeStroke = cat.currentStep().renderCommand.animationState.petStrokeCount
        let petRes = cat.handlePet().renderCommand.animationState
        #expect(petRes.action == .petted)
        #expect(petRes.posture == .sideRestLeft)
        #expect(petRes.petStrokeCount == beforeStroke + 1)
        #expect(cat.relationship.snapshot().intimacyDays == 1)

        // After affectionate in-place sleep pet completes, cat wakes gently through .stretch(posture: .sideRestLeft)!
        let waking = advance(cat, mono: clock, by: 1.7).renderCommand.animationState
        #expect(waking.action == .stretch)
        #expect(waking.posture == .sideRestLeft)

        // 2. Petting mid-waking-stretch gives instant stroke feedback and finishes forward (never snapping early or rewinding) into seated .petted!
        let midStrokeBefore = waking.petStrokeCount
        let midStretchPet = cat.handlePet().renderCommand.animationState
        #expect(midStretchPet.action == .stretch)
        #expect(midStretchPet.posture == .sideRestLeft)
        #expect(midStretchPet.petStrokeCount == midStrokeBefore + 1)
        #expect(cat.relationship.snapshot().intimacyDays == 1) // same day -> no double care credit

        var transitionedToSeatedPetted = false
        for _ in 0..<180 {
            clock.advance(by: 1.0 / 12.0)
            let s = cat.tick().renderCommand.animationState
            if s.action == .petted && s.posture == .seated {
                transitionedToSeatedPetted = true
                break
            }
        }
        #expect(transitionedToSeatedPetted)
    }

    @Test("Three pettings trigger full 3-cycle kneading into settled loaf, single yawn completes once without re-entry, and scratchEar interrupts safely")
    func scratchKneadToLoafAndSingleYawnContinuity() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let wall = FakeWallClock(start: calendar.date(from: DateComponents(year: 2026, month: 6, day: 5, hour: 10))!)
        let (cat, clock, defaults, suite) = makeCoordinator(usesSpriteSheets: false, wallClock: wall, idleSeconds: 1.5)
        defer { defaults.removePersistentDomain(forName: suite) }

        func advanceUntil(_ predicate: (PetAnimationState) -> Bool, maxSeconds: Double = 600) -> PetAnimationState {
            let deadline = clock.now() + maxSeconds
            var s = cat.currentStep().renderCommand.animationState
            while clock.now() < deadline && !predicate(s) {
                clock.advance(by: 1.0 / 30.0)
                s = cat.tick().renderCommand.animationState
            }
            #expect(predicate(s))
            return s
        }

        _ = advance(cat, mono: clock, by: 4.0)

        // 1. Three seated pettings -> full .knead (~4.33s budget, not cut short at 3.0s) -> settles directly into .loaf (.loafed)!
        for i in 1...3 {
            _ = cat.handlePet()
            _ = advanceUntil({ $0.action == .petted }, maxSeconds: 2)
            if i < 3 {
                _ = advanceUntil({ $0.action == .idle && $0.posture == .seated }, maxSeconds: 10)
            }
        }
        let kneadStart = advanceUntil({ $0.action == .knead }, maxSeconds: 10)
        #expect(kneadStart.posture == .seated)
        let tKneadStart = clock.now()
        let loafAfterKnead = advanceUntil({ $0.action == .loaf }, maxSeconds: 6)
        let kneadElapsed = clock.now() - tKneadStart
        #expect(kneadElapsed >= 4.2 && kneadElapsed < 4.6)
        #expect(loafAfterKnead.posture == .loafed)
        #expect(cat.relationship.snapshot().intimacyDays == 1)

        // Let cat rise naturally back to seated
        _ = advanceUntil({ $0.action == .idle && $0.posture == .seated }, maxSeconds: 60)

        // 2. Single yawn (.yawn) completes in ~2.83s (single non-looping pass, zero re-entry) and returns cleanly to seated .idle!
        _ = advanceUntil({ $0.action == .yawn }, maxSeconds: 300)
        let tYawnStart = clock.now()
        let afterYawn = advanceUntil({ $0.action == .idle }, maxSeconds: 5)
        let yawnElapsed = clock.now() - tYawnStart
        #expect(yawnElapsed >= 2.6 && yawnElapsed <= 3.1)
        #expect(afterYawn.posture == .seated)

        // 3. Mid-scratchEar petting interrupts smoothly into seated .petted without double-crediting daily care!
        _ = advanceUntil({ $0.action == .scratchEar }, maxSeconds: 300)
        _ = advance(cat, mono: clock, by: 1.0)
        let midScratchPet = cat.handlePet().renderCommand.animationState
        #expect(midScratchPet.action == .petted)
        #expect(midScratchPet.posture == .seated)
        #expect(cat.relationship.snapshot().intimacyDays == 1)
    }

    @Test("Wand play transitions through proximity probing, coiled crouch, forward pounce, active cradling satisfaction, and smooth missed-pounce gaze recovery")
    func wandProximityProbeForwardPounceAndSmoothMissRecovery() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let wall = FakeWallClock(start: calendar.date(from: DateComponents(year: 2026, month: 6, day: 6, hour: 11))!)
        let (cat, clock, defaults, suite) = makeCoordinator(usesSpriteSheets: false, wallClock: wall)
        defer { defaults.removePersistentDomain(forName: suite) }

        _ = advance(cat, mono: clock, by: 4.0)
        _ = cat.requestPlay()
        while !cat.currentStep().renderCommand.isPlayFocused {
            _ = advance(cat, mono: clock, by: 1.0 / 24.0)
        }
        #expect(cat.currentStep().renderCommand.animationState.action == .play)
        #expect(cat.currentStep().renderCommand.animationState.wandPhase == .none)

        // 1. Upper arc glide stays in alert upright tracking (.none), then low proximity (<76pt) enters .probing!
        _ = cat.moveWand(to: CGPoint(x: 135, y: 98))
        #expect(advance(cat, mono: clock, by: 0.1).renderCommand.animationState.wandPhase == .none)

        _ = cat.moveWand(to: CGPoint(x: 52, y: 24))
        let probing = advance(cat, mono: clock, by: 0.12).renderCommand.animationState
        #expect(probing.wandPhase == .probing)
        #expect(probing.posture == .crouched)

        // 2. Pausing >=0.25s enters coiled .crouching (.stalk); pulling out of grab zone right before 0.80s cancels pounce!
        let crouching = advance(cat, mono: clock, by: 0.40).renderCommand.animationState
        #expect(crouching.action == .stalk)
        #expect(crouching.wandPhase == .crouching)

        _ = cat.moveWand(to: CGPoint(x: 52, y: 42))
        _ = advance(cat, mono: clock, by: 0.35)
        #expect(cat.currentStep().renderCommand.wandState?.succeeded == false)

        // 3. Holding in left grab zone triggers forward .pouncing (directly from .crouched, never popping to .seated!) -> active cradling .satisfied -> .releasing!
        _ = cat.moveWand(to: CGPoint(x: 50, y: 20))
        var sawPouncing = false
        var sawSatisfied = false
        var satisfiedTargets: [CGPoint] = []
        for _ in 0..<300 {
            clock.advance(by: 1.0 / 60.0)
            let step = cat.tick()
            let anim = step.renderCommand.animationState
            if anim.wandPhase == .pouncing {
                sawPouncing = true
                #expect(anim.posture == .crouched)
            }
            if anim.wandPhase == .satisfied, let dt = step.renderCommand.wandState?.displayTarget {
                sawSatisfied = true
                satisfiedTargets.append(dt)
            }
            if step.renderCommand.wandState == nil { break }
        }
        #expect(sawPouncing)
        #expect(sawSatisfied)
        let xs = satisfiedTargets.map(\.x)
        #expect((xs.max() ?? 0) - (xs.min() ?? 0) > 0.8) // active cradling/batting micro-motion, not frozen!
        #expect(cat.relationship.snapshot().intimacyDays == 1)

        // 4. Right-side stalk + quick flick escape -> .missedPounce -> smooth Hermite gaze recovery (no 1-frame snap >16 units) & no double care credit!
        _ = cat.requestPlay()
        while !cat.currentStep().renderCommand.isPlayFocused {
            _ = advance(cat, mono: clock, by: 1.0 / 24.0)
        }
        _ = cat.moveWand(to: CGPoint(x: 132, y: 22))
        _ = advance(cat, mono: clock, by: 0.45)
        #expect(cat.currentStep().renderCommand.animationState.action == .stalk)

        for i in 1...8 {
            clock.advance(by: 0.016)
            _ = cat.moveWand(to: CGPoint(x: 132.0 - Double(i) * 8.0, y: 22.0 + Double(i) * 7.0))
            _ = cat.tick()
        }
        #expect(cat.currentStep().renderCommand.animationState.action == .missedPounce)

        var prevX = cat.currentStep().renderCommand.animationState.wandLookX ?? 0
        var prevY = cat.currentStep().renderCommand.animationState.wandLookY ?? 0
        var maxStep = 0.0
        for _ in 0..<65 {
            clock.advance(by: 1.0 / 60.0)
            let anim = cat.tick().renderCommand.animationState
            let curX = anim.wandLookX ?? prevX
            let curY = anim.wandLookY ?? prevY
            maxStep = max(maxStep, hypot(curX - prevX, curY - prevY))
            prevX = curX
            prevY = curY
        }
        #expect(maxStep < 14.0)
        cat.endPlay()
        #expect(cat.relationship.snapshot().intimacyDays == 1)
    }

    @Test("Ticket 06: Constant-scale 144pt 4-stage trusted invitation (prep pet, inviting response, 8s ignore, mid-care cancel, sleep/toggle)")
    func constantScaleTrustedInvitationFourStageLifecycle() {
        let suite = "com.pixelpals.tests.t06.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let clock = FakeMonotonicClock(start: 100)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        var wallDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9))!

        let manifest = SequenceManifest.builtInDefault
        let atlas = AtlasCacheManager(manifest: manifest, backend: FakeAtlasBackend(), clock: clock)
        let rel = PetRelationship(defaults: defaults, calendar: cal, now: { wallDate }, elapsed: { clock.now() })
        _ = rel.consumeFeedingGuide()

        for _ in 0..<7 {
            _ = rel.recordPetting()
            wallDate = wallDate.addingTimeInterval(86400)
            clock.advance(by: 60)
        }
        #expect(rel.snapshot().stage == .trusted && rel.canInviteToday)

        let cat = PetBehaviorCoordinator(
            relationship: rel,
            atlasManager: atlas,
            manifest: manifest,
            usesSpriteSheets: false,
            monotonicClock: clock,
            idleDelay: { 30 },
            nuzzleDelay: { 99999 },
            invitationDelay: { 1.0 },
            reduceMotion: { false }
        )

        func stepTick() -> CoordinatorStepResult {
            clock.advance(by: 1.0 / 24.0)
            wallDate = wallDate.addingTimeInterval(1.0 / 24.0)
            return cat.tick()
        }

        // 1. Preparation-phase petting response + constant 144pt standard canvasStyle!
        while cat.currentStep().renderCommand.animationState.action != .invitation {
            _ = stepTick()
        }
        let prepCmd = cat.currentStep().renderCommand
        #expect(prepCmd.canvasStyle == .standard)
        #expect(prepCmd.animationState.invitePhase == .preparing)

        let stroke0 = prepCmd.animationState.petStrokeCount
        let days0 = rel.snapshot().intimacyDays
        let prepResp = cat.handlePet()
        #expect(prepResp.renderCommand.animationState.invitePhase == .responded)
        #expect(prepResp.renderCommand.animationState.petStrokeCount == stroke0 + 1)
        #expect(rel.snapshot().intimacyDays == days0 + 1)

        var sawRespondedRetract = false
        while cat.currentStep().renderCommand.animationState.action == .invitation {
            if stepTick().renderCommand.animationState.invitePhase == .retracting {
                sawRespondedRetract = true
            }
        }
        #expect(sawRespondedRetract)

        // 2. Next day: Inviting-window tap tip (zero bounce/abort) + menu/accessibility respondToInvitation()
        wallDate = wallDate.addingTimeInterval(86400)
        _ = cat.handleWillSleep()
        _ = cat.handleDidWake()
        while cat.currentStep().renderCommand.animationState.invitePhase != .inviting {
            _ = stepTick()
        }
        let bounce0 = cat.currentStep().renderCommand.animationState.bounceCount
        let tapStep = cat.handleClick()
        #expect(tapStep.renderCommand.animationState.action == .invitation)
        #expect(tapStep.renderCommand.animationState.bounceCount == bounce0)

        let stroke1 = tapStep.renderCommand.animationState.petStrokeCount
        let menuResp = cat.respondToInvitation()
        #expect(menuResp.renderCommand.animationState.invitePhase == .responded)
        #expect(menuResp.renderCommand.animationState.petStrokeCount == stroke1 + 1)
        while cat.currentStep().renderCommand.animationState.action == .invitation {
            _ = stepTick()
        }

        // 3. Next day: Unresponded 8.0s timeout -> calm Stage 4 retraction without care credit
        wallDate = wallDate.addingTimeInterval(86400)
        _ = cat.handleWillSleep()
        _ = cat.handleDidWake()
        while cat.currentStep().renderCommand.animationState.invitePhase != .inviting {
            _ = stepTick()
        }
        let daysBeforeIgnore = rel.snapshot().intimacyDays
        var sawIgnoreRetract = false
        while cat.currentStep().renderCommand.animationState.action == .invitation {
            if stepTick().renderCommand.animationState.invitePhase == .retracting {
                sawIgnoreRetract = true
            }
        }
        #expect(sawIgnoreRetract)
        #expect(rel.snapshot().intimacyDays == daysBeforeIgnore)

        // 4. Next day: Mid-invitation switch to wand play -> safe retraction before play focus!
        wallDate = wallDate.addingTimeInterval(86400)
        _ = cat.handleWillSleep()
        _ = cat.handleDidWake()
        while cat.currentStep().renderCommand.animationState.invitePhase != .inviting {
            _ = stepTick()
        }
        let playReq = cat.requestPlay()
        #expect(playReq.renderCommand.animationState.invitePhase == .retracting)
        while !cat.currentStep().renderCommand.isPlayFocused {
            _ = stepTick()
        }
        cat.endPlay()
        while cat.currentStep().renderCommand.wandState != nil {
            _ = stepTick()
        }

        // 5. Next day: Toggle invitations off cancels active invitation; hide/wake keeps switch honored!
        wallDate = wallDate.addingTimeInterval(86400)
        _ = cat.handleWillSleep()
        _ = cat.handleDidWake()
        while cat.currentStep().renderCommand.animationState.invitePhase != .inviting {
            _ = stepTick()
        }
        let toggledOff = cat.toggleInvitations()
        #expect(!cat.makeMenuState().invitationsEnabled)
        #expect(toggledOff.renderCommand.animationState.invitePhase == .retracting)
        while cat.currentStep().renderCommand.animationState.action == .invitation {
            _ = stepTick()
        }
        for _ in 0..<120 {
            #expect(stepTick().renderCommand.animationState.action != .invitation)
        }
        _ = cat.toggleInvitations()
        #expect(cat.makeMenuState().invitationsEnabled)
    }

    @Test("Ticket 07: Contextual companionship suppresses abrupt post-play deep sleep, favors peaceful posture retention, and preserves reduceMotion/sleep/memory/sprite-fallback compatibility")
    func contextualCompanionshipArousalAndCompatibility() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let wall = FakeWallClock(start: calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 10))!)
        var reduceMotionFlag = false
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let clock = FakeMonotonicClock(start: 100)
        let backend = FakeAtlasBackend()
        let atlas = AtlasCacheManager(manifest: .builtInDefault, backend: backend, clock: clock, idleEvictionSeconds: 30)
        let rel = PetRelationship(defaults: defaults, calendar: calendar, now: { wall.now() }, elapsed: { clock.now() })
        _ = rel.consumeFeedingGuide()

        let cat = PetBehaviorCoordinator(
            relationship: rel,
            atlasManager: atlas,
            manifest: .builtInDefault,
            usesSpriteSheets: false,
            monotonicClock: clock,
            idleDelay: { 10 },
            nuzzleDelay: { 99999 },
            invitationDelay: { 99999 },
            reduceMotion: { reduceMotionFlag }
        )

        _ = advance(cat, mono: clock, by: 4.0)

        // 1. High-arousal post-wand window (<50s): ZERO abrupt deep sleep (.sideRestLeft/.sideRestRight/.rest/.drowsy/.yawn)!
        _ = cat.requestPlay()
        while !cat.currentStep().renderCommand.isPlayFocused {
            _ = advance(cat, mono: clock, by: 1.0 / 24.0)
        }
        _ = cat.moveWand(to: CGPoint(x: 50, y: 20))
        _ = advance(cat, mono: clock, by: 0.4)
        cat.endPlay()
        while cat.currentStep().renderCommand.wandState != nil {
            _ = advance(cat, mono: clock, by: 1.0 / 24.0)
        }

        let sleepActions: Set<SemanticPetAction> = [.sideRestLeft, .sideRestRight, .rest, .drowsy, .yawn]
        for _ in 0..<(50 * 10) {
            let s = advance(cat, mono: clock, by: 0.1).renderCommand.animationState
            #expect(!sleepActions.contains(s.action))
        }

        // 2. Long undisturbed companionship (550s): peaceful postures dominate (>50% of time), pre-sleep cue precedes lateral sleep!
        var peacefulTicks = 0
        let totalTicks = 550 * 5
        var sawPreSleepCue = false
        var preSleepPrecededLateral = true
        var sawLateralNap = false
        for _ in 0..<totalTicks {
            let s = advance(cat, mono: clock, by: 0.2).renderCommand.animationState
            if [.idle, .loaf, .sideRestLeft, .sideRestRight, .rest].contains(s.action) {
                peacefulTicks += 1
            }
            if [.loaf, .yawn, .drowsy, .knead].contains(s.action) {
                sawPreSleepCue = true
            }
            if [.sideRestLeft, .sideRestRight].contains(s.action) {
                sawLateralNap = true
                if !sawPreSleepCue {
                    preSleepPrecededLateral = false
                }
            }
        }
        #expect(Double(peacefulTicks) / Double(totalTicks) > 0.50)
        #expect(sawPreSleepCue && sawLateralNap && preSleepPrecededLateral)

        // 3. System compatibility: screen change cancels active play; memory pressure & sleep/wake pause timer cleanly; reduceMotion sleeps multi-second!
        _ = cat.requestPlay()
        while !cat.currentStep().renderCommand.isPlayFocused {
            _ = advance(cat, mono: clock, by: 0.05)
        }
        _ = cat.handleScreenChanged()
        while cat.currentStep().renderCommand.wandState != nil {
            _ = advance(cat, mono: clock, by: 0.05)
        }
        #expect(!cat.currentStep().renderCommand.isPlayFocused)

        _ = cat.handleMemoryPressure()
        let sleepStep = cat.handleWillSleep()
        #expect(sleepStep.scheduleDirective == .paused)
        _ = cat.handleDidWake()
        let hiddenStep = cat.setVisible(false)
        #expect(hiddenStep.scheduleDirective == .paused)
        _ = cat.setVisible(true)

        reduceMotionFlag = true
        let rmStep = advance(cat, mono: clock, by: 0.5)
        if case .after(let delay) = rmStep.scheduleDirective {
            #expect(delay >= 4.0)
        } else {
            Issue.record("Expected multi-second low-power wakeup in reduceMotion idle")
        }
        reduceMotionFlag = false

        // 4. Legacy sprite-sheet fallback when pet.riv is absent (`setUsesSpriteSheets(true)`): care & growth continue safely!
        cat.setUsesSpriteSheets(true)
        let daysBefore = rel.snapshot().intimacyDays
        let fallbackPet = cat.handlePet()
        #expect(fallbackPet.renderCommand.sheet == .petted || fallbackPet.renderCommand.sheet == .idle || fallbackPet.renderCommand.sheet == .quiet)
        _ = advance(cat, mono: clock, by: 3.0)
        #expect(rel.snapshot().intimacyDays == daysBefore + 1)
    }
}
