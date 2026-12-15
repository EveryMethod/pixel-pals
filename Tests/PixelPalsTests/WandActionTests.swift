import Foundation
import CoreGraphics
import Testing
@testable import PixelPalsCore

@Suite("WandAction Pure Interaction Rules (T03)")
struct WandActionTests {
    @Test("Movement clamps to play area, reaches on low hover, resets dwell when moved away, grabs on dwell")
    func wandGrabFlow() {
        var wand = WandAction()
        #expect(wand.phase == .playing)
        #expect(!wand.canGrab)

        // Move out of bounds -> clamped
        wand.move(to: CGPoint(x: 999, y: -50))
        #expect(wand.target.x == wand.area.maxX)
        #expect(wand.target.y == wand.area.minY)

        // Move into right grab zone (x: 108...150, y: 8...32)
        wand.move(to: CGPoint(x: 125, y: 20))
        #expect(wand.canGrab)
        #expect(wand.side == 1)

        // Advance almost enough to grab (reach reaches 5 in 0.5s, dwell needs 0.8s)
        wand.advance(0.7)
        #expect(wand.phase == .playing)
        #expect(wand.reach >= 5)

        // Move out of grab zone right before threshold -> dwell resets, no grab!
        wand.move(to: CGPoint(x: 125, y: 90))
        #expect(!wand.canGrab)
        wand.advance(0.3)
        #expect(wand.phase == .playing)
        #expect(!wand.succeeded)

        // Move into left grab zone (x: 30...72, y: 8...32) and dwell until grab
        wand.move(to: CGPoint(x: 52, y: 18))
        #expect(wand.canGrab)
        // Let right reach retract and left reach extend + dwell
        for _ in 0..<60 {
            wand.advance(0.05)
            if wand.phase == .grabbing { break }
        }
        #expect(wand.phase == .grabbing)
        #expect(wand.side == -1)

        // The feather stays put during the reach, then travels with the fully extended paw.
        let contact = wand.target
        wand.advance(0.20)
        #expect(wand.pawExtension > 0 && wand.pawExtension < 1)
        #expect(wand.displayTarget == contact)
        wand.advance(0.30)
        #expect(wand.pawExtension == 1)
        #expect(wand.displayTarget != contact)
        wand.advance(0.50)
        #expect(wand.succeeded)
        #expect(wand.phase == .satisfied)
        #expect(wand.pawExtension == 1)
        wand.cancel()
        #expect(wand.pawExtension == 1)
        wand.advance(0.1)
        #expect(wand.pawExtension > 0 && wand.pawExtension < 1)
        wand.advance(3.0)
        #expect(wand.isFinished)
    }

    @Test("Cancel and 30s timeout finish cleanly without succeeding")
    func wandCancelAndTimeout() {
        var cancelled = WandAction()
        cancelled.move(to: CGPoint(x: 130, y: 20))
        cancelled.advance(0.4)
        cancelled.cancel()
        #expect(cancelled.phase == .returning)
        cancelled.advance(3.0)
        #expect(cancelled.isFinished)
        #expect(!cancelled.succeeded)

        var timedOut = WandAction()
        timedOut.advance(30.1)
        #expect(timedOut.phase == .returning || timedOut.phase == .finished)
        timedOut.advance(5.0)
        #expect(timedOut.isFinished)
        #expect(!timedOut.succeeded)
    }
}
