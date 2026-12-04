import Foundation
import CoreGraphics

public func isPetGesture(elapsed: TimeInterval, distance: CGFloat) -> Bool {
    elapsed >= 0.6 || (elapsed >= 0.25 && distance >= 16 && Double(distance) / elapsed <= 120)
}

public enum PetGestureOutcome: Equatable {
    case none
    case click
    case pet
}

public struct PetGestureTracker {
    private enum Phase { case idle, pressed, leftCat, dragging }
    private var phase = Phase.idle
    private var pressStartedAt: TimeInterval = 0
    private var startPoint: CGPoint = .zero
    private var previousPoint: CGPoint = .zero
    private var distance: CGFloat = 0

    public init() {}

    public var isPressing: Bool { phase == .pressed }
    public var dragAnchor: CGPoint? { phase == .dragging ? startPoint : nil }

    public func remainingLongPressDelay(now: TimeInterval) -> TimeInterval? {
        guard isPressing else { return nil }
        return max(0, (pressStartedAt + 0.6) - now)
    }

    public mutating func begin(at point: CGPoint, now: TimeInterval) {
        phase = .pressed
        startPoint = point
        pressStartedAt = now
        previousPoint = point
        distance = 0
    }

    public mutating func drag(to point: CGPoint, isOnCat: Bool, now: TimeInterval) -> PetGestureOutcome {
        guard phase == .pressed || phase == .leftCat else { return .none }
        let elapsed = max(0, now - pressStartedAt)
        if elapsed <= 0.2 && hypot(point.x - startPoint.x, point.y - startPoint.y) >= 16 {
            phase = .dragging
            return .none
        }
        // A press near the silhouette edge can leave it before reaching the drag threshold.
        guard isOnCat && phase == .pressed else {
            phase = elapsed <= 0.2 ? .leftCat : .idle
            return .none
        }
        distance += hypot(point.x - previousPoint.x, point.y - previousPoint.y)
        previousPoint = point
        if isPetGesture(elapsed: elapsed, distance: distance) {
            phase = .idle
            return .pet
        }
        return .none
    }

    public mutating func end(at point: CGPoint, isOnCat: Bool, now: TimeInterval) -> PetGestureOutcome {
        defer { phase = .idle }
        guard isPressing, isOnCat else { return .none }
        let elapsed = max(0, now - pressStartedAt)
        if isPetGesture(elapsed: elapsed, distance: distance) {
            return .pet
        } else if distance < 8 {
            return .click
        }
        return .none
    }

    public mutating func checkLongPress(now: TimeInterval) -> PetGestureOutcome {
        if isPressing && now - pressStartedAt >= 0.6 {
            phase = .idle
            return .pet
        }
        return .none
    }

    public mutating func cancel() {
        phase = .idle
    }
}
