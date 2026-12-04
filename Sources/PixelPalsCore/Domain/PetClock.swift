import Foundation

public protocol MonotonicClock {
    func now() -> TimeInterval
}

public protocol WallClock {
    func now() -> Date
}

public final class SystemMonotonicClock: MonotonicClock {
    public static let shared = SystemMonotonicClock()
    private let origin: ContinuousClock.Instant

    public init(origin: ContinuousClock.Instant = ContinuousClock.now) {
        self.origin = origin
    }

    public func now() -> TimeInterval {
        let components = origin.duration(to: .now).components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

public struct SystemWallClock: WallClock {
    public init() {}
    public func now() -> Date { Date() }
}
