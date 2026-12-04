import Foundation
@testable import PixelPalsCore

final class FakeMonotonicClock: MonotonicClock {
    var current: TimeInterval
    init(start: TimeInterval = 100) {
        self.current = start
    }
    func now() -> TimeInterval { current }
    func advance(by seconds: TimeInterval) { current += seconds }
}

final class FakeWallClock: WallClock {
    var current: Date
    init(start: Date) {
        self.current = start
    }
    func now() -> Date { current }
}

final class FakeAtlasHandle: AtlasResourceHandle {
    let metadata: AtlasImageMetadata
    init(metadata: AtlasImageMetadata) {
        self.metadata = metadata
    }
}

final class FakeAtlasBackend: AtlasBackend {
    var overrides: [SheetID: AtlasImageMetadata?] = [:]
    var failSheets: Set<SheetID> = []
    var loadCalls: [SheetID: Int] = [:]
    var evictedSheets: [SheetID] = []

    func loadSheet(id: SheetID, spec: SheetSpec) -> AtlasResourceHandle? {
        loadCalls[id, default: 0] += 1
        if failSheets.contains(id) {
            return nil
        }
        if let override = overrides[id] {
            guard let meta = override else { return nil }
            return FakeAtlasHandle(metadata: meta)
        }
        let meta = AtlasImageMetadata(
            pixelWidth: spec.pixelWidth,
            pixelHeight: spec.pixelHeight,
            hasAlpha: true,
            topLeftAlpha: 0.0
        )
        return FakeAtlasHandle(metadata: meta)
    }

    func didEvictSheet(id: SheetID) {
        evictedSheets.append(id)
    }
}

func makeIsolatedDefaults() -> (UserDefaults, String) {
    let suite = "dev.pixelpals.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return (defaults, suite)
}
