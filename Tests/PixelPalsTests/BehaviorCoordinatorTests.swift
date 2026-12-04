import Foundation
import CoreGraphics
import Testing
@testable import PixelPalsCore

@Suite("PetBehaviorCoordinator High-Level Seam (T01-T07)")
struct BehaviorCoordinatorTests {
    @Test("Fast displacement from the silhouette edge moves the pet without petting or bouncing")
    func dragPetFromEdge() {
        let h = makeHarness()
        defer { h.cleanup() }
        let pet = h.coordinator
        let start = CGPoint(x: 45, y: 60)
        _ = pet.handleMouseDown(at: start, isOnCat: true)
        h.mono.advance(by: 0.04)
        _ = pet.handleMouseDragged(to: CGPoint(x: 40, y: 60), isOnCat: false)
        h.mono.advance(by: 0.04)
        _ = pet.handleMouseDragged(to: CGPoint(x: 29, y: 60), isOnCat: false)
        #expect(pet.windowDragAnchor == start)
        _ = h.advanceAndTick(by: 1)
        _ = pet.handleMouseDragged(to: CGPoint(x: 42, y: 60), isOnCat: true)
        #expect(pet.windowDragAnchor == start)
        let released = pet.handleMouseUp(at: start, isOnCat: true).renderCommand.animationState
        #expect(pet.windowDragAnchor == nil)
        #expect(released.petStrokeCount == 0)
        #expect(released.bounceCount == 0)

        _ = pet.handleMouseDown(at: start, isOnCat: true)
        for x in [51, 45, 51, 45] {
            h.mono.advance(by: 0.04)
            _ = pet.handleMouseDragged(to: CGPoint(x: x, y: 60), isOnCat: true)
            #expect(pet.windowDragAnchor == nil)
        }
        h.mono.advance(by: 0.16)
        _ = pet.handleMouseUp(at: start, isOnCat: true)
        let stroke = h.advanceAndTick(by: 4)
        #expect(stroke.renderCommand.animationState.petStrokeCount == 1)
    }

    private struct Harness {
        let defaults: UserDefaults
        let suite: String
        let mono: FakeMonotonicClock
        let wall: FakeWallClock
        let backend: FakeAtlasBackend
        let atlasManager: AtlasCacheManager
        let relationship: PetRelationship
        let coordinator: PetBehaviorCoordinator
        let reduceMotionBox: Box<Bool>

        final class Box<T> {
            var value: T
            init(_ value: T) { self.value = value }
        }

        func cleanup() {
            defaults.removePersistentDomain(forName: suite)
        }

        func advanceAndTick(by seconds: TimeInterval, step: TimeInterval = 1.0 / 24) -> CoordinatorStepResult {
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
    }

    private func makeHarness(
        manifest: SequenceManifest = .builtInDefault,
        reduceMotion: Bool = false,
        idleEvictionSeconds: TimeInterval = 30,
        configureBackend: (FakeAtlasBackend) -> Void = { _ in }
    ) -> Harness {
        let (defaults, suite) = makeIsolatedDefaults()
        let mono = FakeMonotonicClock(start: 100)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let wall = FakeWallClock(start: calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))!)

        let backend = FakeAtlasBackend()
        configureBackend(backend)
        let atlasManager = AtlasCacheManager(
            manifest: manifest,
            backend: backend,
            clock: mono,
            idleEvictionSeconds: idleEvictionSeconds
        )
        let relationship = PetRelationship(
            defaults: defaults,
            calendar: calendar,
            now: { wall.now() },
            elapsed: { mono.now() }
        )
        // Consume initial feeding guide by default so feedback assertions stay clean
        _ = relationship.consumeFeedingGuide()

        let box = Harness.Box(reduceMotion)
        let coordinator = PetBehaviorCoordinator(
            relationship: relationship,
            atlasManager: atlasManager,
            manifest: manifest,
            monotonicClock: mono,
            idleDelay: { 10 },
            nuzzleDelay: { 180 },
            invitationDelay: { 1800 },
            reduceMotion: { box.value }
        )
        return Harness(
            defaults: defaults,
            suite: suite,
            mono: mono,
            wall: wall,
            backend: backend,
            atlasManager: atlasManager,
            relationship: relationship,
            coordinator: coordinator,
            reduceMotionBox: box
        )
    }

    @Test("T01: Single-channel exclusivity, single-slot queuing, and busy conflict feedback")
    func singleChannelExclusivityAndSingleSlotQueue() {
        let h = makeHarness()
        defer { h.cleanup() }

        // Starts in initial idle glance playing -> requesting feeding queues in single pending slot
        let queued = h.coordinator.requestFeeding()
        #expect(h.coordinator.pendingIntent == .feeding)
        #expect(queued.bubbleState.message == "准备开饭…")

        // Repeated click/pet/play during pending feeding are rejected with clear feedback (no silent stacking)
        let clickDuringFeed = h.coordinator.handleClick()
        #expect(clickDuringFeed.bubbleState.message == "正在吃饭")
        #expect(h.coordinator.pendingIntent == .feeding)

        let playDuringFeed = h.coordinator.requestPlay()
        #expect(playDuringFeed.bubbleState.message == "稍等一下，正在照料")
        #expect(h.coordinator.pendingIntent == .feeding)

        // Advance until initial idle glance finishes -> feeding starts automatically
        _ = h.advanceAndTick(by: 4.0)
        if case .feeding = h.coordinator.activeAction {
            #expect(h.coordinator.pendingIntent == nil)
        } else {
            Issue.record("Expected feeding to start after idle glance finished, got \(h.coordinator.activeAction)")
        }

        // Complete feeding (~1166 frames at 24Hz = ~49s)
        _ = h.advanceAndTick(by: 55.0)
        #expect(h.relationship.snapshot().didGrowToday)
        #expect(!h.relationship.snapshot().canFeed)

        // Now full -> requesting feeding again gives clear feedback and stays idle
        let fullRes = h.coordinator.requestFeeding()
        #expect(fullRes.bubbleState.message == "已经吃饱了")
        #expect(h.coordinator.pendingIntent == nil)
    }

    @Test("T02: Hide and sleep clear pending intent, abort interruptible actions, pause timer, and never replay stale intent")
    func hideAndSleepCleanup() {
        let h = makeHarness()
        defer { h.cleanup() }

        // Queue feeding during initial idle glance
        _ = h.coordinator.requestFeeding()
        #expect(h.coordinator.pendingIntent == .feeding)

        // Hide cat -> pending intent cleared, paused timer, returns to idle neutral
        let hidden = h.coordinator.setVisible(false)
        #expect(h.coordinator.pendingIntent == nil)
        #expect(hidden.scheduleDirective == .paused)
        #expect(!hidden.bubbleState.isVisible)
        if case .idle(0, false, nil) = h.coordinator.activeAction {
        } else {
            Issue.record("Expected neutral idle on hide, got \(h.coordinator.activeAction)")
        }

        // Show cat again and advance -> stale feeding MUST NOT replay
        let shown = h.coordinator.setVisible(true)
        #expect(shown.scheduleDirective != .paused)
        _ = h.advanceAndTick(by: 2.0)
        if case .feeding = h.coordinator.activeAction {
            Issue.record("Stale feeding replayed after hide/show")
        }

        // Start play (wait through any breath-return so wand is active), then sleep -> play aborted, timer paused, wake stays clean
        _ = h.coordinator.requestPlay()
        _ = h.advanceAndTick(by: 1.0)
        if case .wand = h.coordinator.activeAction {
        } else {
            Issue.record("Expected wand active after breath-return, got \(h.coordinator.activeAction)")
        }
        let slept = h.coordinator.handleWillSleep()
        #expect(slept.scheduleDirective == .paused)
        #expect(h.coordinator.pendingIntent == nil)
        #expect(!h.coordinator.isPlayInProgress)

        let woke = h.coordinator.handleDidWake()
        #expect(woke.scheduleDirective != .paused)
        #expect(!h.coordinator.isPlayInProgress)
    }

    @Test("T03: End-to-end wand play via coordinator settles care once on grab and zero on cancel")
    func wandPlayCoordinatorIntegration() {
        let h = makeHarness()
        defer { h.cleanup() }

        // Finish startup idle glance first
        _ = h.advanceAndTick(by: 4.0)

        // Cancel flow: zero care growth
        _ = h.coordinator.requestPlay()
        _ = h.advanceAndTick(by: 1.0)
        #expect(h.coordinator.isPlayInProgress)
        _ = h.coordinator.moveWand(to: CGPoint(x: 130, y: 20))
        _ = h.advanceAndTick(by: 0.4)
        _ = h.coordinator.endPlay()
        _ = h.advanceAndTick(by: 3.0)
        #expect(!h.coordinator.isPlayInProgress)
        #expect(h.relationship.snapshot().intimacyDays == 0)

        // Successful grab flow: settles care exactly once
        _ = h.coordinator.requestPlay()
        _ = h.advanceAndTick(by: 1.0)
        let moveRes = h.coordinator.moveWand(to: CGPoint(x: 128, y: 18))
        #expect(moveRes.bubbleState.message == "停住，让它抓住试试")
        _ = h.advanceAndTick(by: 4.0)
        #expect(!h.coordinator.isPlayInProgress)
        #expect(h.relationship.snapshot().intimacyDays == 1)
        #expect(h.relationship.snapshot().didGrowToday)
    }

    @Test("T04: Event-driven UI avoids redundant bubble/menu updates and extends wakeup intervals during long holds or reduced motion")
    func eventDrivenUIAndDynamicScheduling() {
        let h = makeHarness(reduceMotion: true)
        defer { h.cleanup() }

        // Finish initial idle glance
        _ = h.advanceAndTick(by: 4.0)
        // Wait for any feedback/guide expiry
        h.mono.advance(by: 2.0)
        _ = h.coordinator.tick()

        // Menu is NEVER recomputed during ticks!
        #expect(h.coordinator.menuBuildCount == 0)

        // In reduceMotion static idle, next wakeup should be extended well beyond 1/24s (around remaining idleDelay ~8s)
        let idleStep = h.coordinator.currentStep()
        if case .after(let delay) = idleStep.scheduleDirective {
            #expect(delay >= 1.0)
        } else {
            Issue.record("Expected extended .after delay in reduced motion idle, got \(idleStep.scheduleDirective)")
        }

        // Subsequent unchanged tick does NOT dirty bubble or recompute menu
        h.mono.advance(by: 1.0)
        let steadyStep = h.coordinator.tick()
        #expect(!steadyStep.bubbleDirty)
        #expect(h.coordinator.menuBuildCount == 0)

        // Opening menu recomputes menu state exactly once
        let menu = h.coordinator.makeMenuState()
        #expect(h.coordinator.menuBuildCount == 1)
        #expect(menu.feedingTitle == "喂食")
        #expect(menu.visibilityTitle == "隐藏猫咪")

        // Hover enters -> bubble dirty & visible; hover exits -> stays visible for 0.4s grace, then hides
        let hoverIn = h.coordinator.handleHoverChanged(isHovering: true)
        #expect(hoverIn.bubbleDirty)
        #expect(hoverIn.bubbleState.isVisible)
        #expect(hoverIn.bubbleState.showsActions)

        let hoverOut = h.coordinator.handleHoverChanged(isHovering: false)
        #expect(hoverOut.bubbleState.isVisible)
        h.mono.advance(by: 0.45)
        let afterGrace = h.coordinator.tick()
        #expect(afterGrace.bubbleDirty)
        #expect(!afterGrace.bubbleState.isVisible)
    }

    @Test("T04: Rest hold frame schedules multi-second wakeup instead of 24Hz polling and wakes immediately on user interaction")
    func restLongHoldDynamicScheduleAndImmediateWake() {
        let h = makeHarness(reduceMotion: false)
        defer { h.cleanup() }

        // Finish initial idle glance
        _ = h.advanceAndTick(by: 4.0)

        // Let unattended time cross 300s, then let current breathing cycle reach neutral so rest triggers
        h.mono.advance(by: 310)
        _ = h.coordinator.tick()
        for _ in 0..<40 {
            if case .leisure(let l) = h.coordinator.activeAction, l.kind == .rest {
                break
            }
            h.mono.advance(by: 0.125)
            _ = h.coordinator.tick()
        }

        // Advance through rest lowering frames (18 frames at 2 ticks = 1.5s) until hold frame index 18 (720 ticks = 30s)
        var reachedHoldDelay: TimeInterval = 0
        for _ in 0..<40 {
            if case .leisure(let l) = h.coordinator.activeAction, l.kind == .rest, l.isLongHoldFrame {
                if case .after(let delay) = h.coordinator.currentStep().scheduleDirective {
                    reachedHoldDelay = delay
                }
                break
            }
            h.mono.advance(by: 1.0 / 12)
            _ = h.coordinator.tick()
        }
        #expect(reachedHoldDelay >= 25.0)

        // User clicks during 30s hold -> wakes immediately and shortens wakeup back to frame cadence!
        let wakeStep = h.coordinator.handleClick()
        if case .after(let delay) = wakeStep.scheduleDirective {
            #expect(delay <= 0.1)
        } else {
            Issue.record("Expected fast wakeup after user interaction")
        }
    }

    @Test("T05 & T06: On-demand loading, eviction, reload, and safe degradation when individual sheets fail")
    func onDemandEvictionAndDegradation() {
        let h = makeHarness(idleEvictionSeconds: 30) { backend in
            backend.failSheets.insert(.play)
        }
        defer { h.cleanup() }

        // Startup only has resident sheets
        #expect(h.atlasManager.loadedSheets() == [.idle, .gaze, .quiet])

        // Broken play sheet degrades ONLY play with feedback; feeding still works
        _ = h.advanceAndTick(by: 4.0)
        let playRes = h.coordinator.requestPlay()
        #expect(playRes.bubbleState.message == "玩耍动作暂时不可用，仍可以喂食或摸摸")
        #expect(!h.coordinator.isPlayInProgress)

        // Feeding loads on demand and plays to completion
        _ = h.coordinator.requestFeeding()
        #expect(h.atlasManager.isLoaded(.feeding))
        #expect(h.atlasManager.isLoaded(.feedingFood))
        _ = h.advanceAndTick(by: 55.0)
        #expect(h.relationship.snapshot().didGrowToday)

        // Idle past 30s eviction window -> feeding sheets evicted automatically
        h.mono.advance(by: 35.0)
        _ = h.coordinator.tick()
        #expect(!h.atlasManager.isLoaded(.feeding))
        #expect(!h.atlasManager.isLoaded(.feedingFood))
    }

    @Test("T07: Wall-clock jumps do not disturb active action timing or hover grace while calendar crossing updates daily growth")
    func wallClockJumpResilience() {
        let h = makeHarness()
        defer { h.cleanup() }

        _ = h.advanceAndTick(by: 4.0)
        _ = h.coordinator.handleClick()
        // Wait through any smooth breath-return until bounce begins
        for _ in 0..<30 {
            if case .bounce = h.coordinator.activeAction { break }
            h.mono.advance(by: 1.0 / 24)
            _ = h.coordinator.tick()
        }
        if case .bounce = h.coordinator.activeAction {
        } else {
            Issue.record("Expected bounce active, got \(h.coordinator.activeAction)")
        }

        // Jump wall clock backward by 3 hours -> bounce unaffected
        h.wall.current = h.wall.current.addingTimeInterval(-10800)
        h.mono.advance(by: 0.2)
        let midBounce = h.coordinator.tick()
        #expect(midBounce.renderCommand.bounceOffset > 0)

        // Jump wall clock forward by 2 days -> daily care grows on the new calendar day
        _ = h.coordinator.handlePet()
        #expect(h.relationship.snapshot().intimacyDays == 1)
        h.wall.current = h.wall.current.addingTimeInterval(86400 * 2)
        _ = h.advanceAndTick(by: 5.0)
        _ = h.coordinator.handlePet()
        #expect(h.relationship.snapshot().intimacyDays == 2)
    }

    @Test("Manifest pacing edits change playback cadence without touching business code")
    func manifestDrivenTimingChangesPlayback() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: packageRoot.appendingPathComponent("assets/sequences.json"))
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var idle = try #require(json["idle"] as? [String: Any])
        // Change first idle frame tick from 12 (0.5s) to 48 (2.0s)
        var ticks = try #require(idle["ticks"] as? [Int])
        ticks[0] = 48
        idle["ticks"] = ticks
        json["idle"] = idle

        let customManifest = SequenceManifest.parse(data: try JSONSerialization.data(withJSONObject: json))
        let h = makeHarness(manifest: customManifest)
        defer { h.cleanup() }

        // At 1.0s, frame 0 should STILL be showing because manifest requested 48 ticks (2.0s)
        _ = h.advanceAndTick(by: 1.0)
        #expect(h.coordinator.currentStep().renderCommand.poseIndex == 0)

        // After 2.1s total, it advances to frame 1
        _ = h.advanceAndTick(by: 1.1)
        #expect(h.coordinator.currentStep().renderCommand.poseIndex >= 1)
    }
}
