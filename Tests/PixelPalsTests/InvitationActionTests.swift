import Foundation
import Testing
@testable import PixelPalsCore

@Suite("InvitationAction Pure Sequence Rules")
struct InvitationActionTests {
    @Test("Stall protection, full frame coverage, early cancel return, and response during prep")
    func invitationActionLifecycle() {
        let spec = SequenceManifest.builtInDefault.invitation!

        // Stall protection: 5s jump is capped to 1/24s so frame 0 is never skipped
        var stalled = InvitationAction(spec: spec)
        stalled.advance(5)
        #expect(stalled.phase == .preparing)
        #expect(stalled.frame == 0)

        // Both responded and unresponded paths visit every frame index
        for path in 0..<2 {
            var action = InvitationAction(spec: spec)
            if path == 0 {
                let didRespond = action.respond()
                #expect(didRespond)
            }
            var visited = Set<Int>()
            for _ in 0..<500 {
                visited.insert(action.frame)
                if action.phase == .finished { break }
                action.advance(0.05)
            }
            #expect(action.phase == .finished)
            #expect(visited == Set(0..<spec.frames.count))
        }

        // Cancel at various times monotonically returns to frame 0
        for time in [0.0, 0.88, 2.76, 7.51] {
            var action = InvitationAction(spec: spec)
            for _ in 0..<Int((time * 24).rounded(.up)) {
                action.advance(1.0 / 24)
            }
            var previous = action.frame
            action.cancel()
            for _ in 0..<100 {
                #expect(action.frame <= previous)
                previous = action.frame
                if action.phase == .finished { break }
                action.advance(0.05)
            }
            #expect(action.phase == .finished)
            #expect(action.frame == 0)
        }

        // Responding during preparation advances cleanly from current frame
        var duringPrep = InvitationAction(spec: spec)
        for _ in 0..<16 { duringPrep.advance(1.0 / 24) }
        let start = duringPrep.frame
        let didRespondDuringPrep = duringPrep.respond()
        #expect(didRespondDuringPrep)
        #expect(duringPrep.frame == start)
        for _ in 0..<3 { duringPrep.advance(1.0 / 24) }
        #expect(duringPrep.frame == start + 1)
    }
}
