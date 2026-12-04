import Foundation
import CoreGraphics
import Testing
@testable import PixelPalsCore

@Suite("Rive Semantic Animation State Projections")
struct RiveAnimationStateTests {
    private func makeCoordinator() -> (PetBehaviorCoordinator, FakeMonotonicClock, UserDefaults, String) {
        let (defaults, suite) = makeIsolatedDefaults()
        let mono = FakeMonotonicClock(start: 100)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let wall = FakeWallClock(start: calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))!)

        let backend = FakeAtlasBackend()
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
            monotonicClock: mono,
            idleDelay: { 10 },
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

    @Test("Hover state is reflected in animationState.isHovering")
    func hoverStatePropagates() {
        let (coordinator, _, defaults, suite) = makeCoordinator()
        defer { defaults.removePersistentDomain(forName: suite) }

        let hovered = coordinator.handleHoverChanged(isHovering: true)
        #expect(hovered.renderCommand.animationState.isHovering == true)

        let unhovered = coordinator.handleHoverChanged(isHovering: false)
        #expect(unhovered.renderCommand.animationState.isHovering == false)
    }
}
