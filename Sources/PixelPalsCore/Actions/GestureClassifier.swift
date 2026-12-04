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
    private var pressStartedAt: TimeInterval?
    private var previousPoint: CGPoint = .zero
    private var distance: CGFloat = 0

    public init() {}

    public var isPressing: Bool { pressStartedAt != nil }

    public func remainingLongPressDelay(now: TimeInterval) -> TimeInterval? {
        guard let started = pressStartedAt else { return nil }
        return max(0, (started + 0.6) - now)
    }

    public mutating func begin(at point: CGPoint, now: TimeInterval) {
        pressStartedAt = now
        previousPoint = point
        distance = 0
    }

    public mutating func drag(to point: CGPoint, isOnCat: Bool, now: TimeInterval) -> PetGestureOutcome {
        guard let started = pressStartedAt else { return .none }
        guard isOnCat else {
            pressStartedAt = nil
            return .none
        }
        distance += hypot(point.x - previousPoint.x, point.y - previousPoint.y)
        previousPoint = point
        let elapsed = max(0, now - started)
        if distance >= 16 && elapsed < 0.2 {
            pressStartedAt = nil
            return .none
        }
        if isPetGesture(elapsed: elapsed, distance: distance) {
            pressStartedAt = nil
            return .pet
        }
        return .none
    }

    public mutating func end(at point: CGPoint, isOnCat: Bool, now: TimeInterval) -> PetGestureOutcome {
        defer { pressStartedAt = nil }
        guard let started = pressStartedAt, isOnCat else { return .none }
        let elapsed = max(0, now - started)
        if isPetGesture(elapsed: elapsed, distance: distance) {
            return .pet
        } else if distance < 8 {
            return .click
        }
        return .none
    }

    public mutating func checkLongPress(now: TimeInterval) -> PetGestureOutcome {
        guard let started = pressStartedAt else { return .none }
        if now - started >= 0.6 {
            pressStartedAt = nil
            return .pet
        }
        return .none
    }

    public mutating func cancel() {
        pressStartedAt = nil
    }
}
