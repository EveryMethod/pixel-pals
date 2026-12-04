import Foundation

public struct AtlasImageMetadata: Equatable {
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let hasAlpha: Bool
    public let topLeftAlpha: Double

    public init(pixelWidth: Int, pixelHeight: Int, hasAlpha: Bool, topLeftAlpha: Double) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.hasAlpha = hasAlpha
        self.topLeftAlpha = topLeftAlpha
    }
}

public protocol AtlasResourceHandle: AnyObject {
    var metadata: AtlasImageMetadata { get }
}

public protocol AtlasBackend: AnyObject {
    func loadSheet(id: SheetID, spec: SheetSpec) -> AtlasResourceHandle?
    func didEvictSheet(id: SheetID)
}

public extension AtlasBackend {
    func didEvictSheet(id: SheetID) {}
}

public enum AtlasValidationFailure: Equatable {
    case missingManifestSpec
    case loadFailed
    case dimensionMismatch(expectedWidth: Int, expectedHeight: Int, actualWidth: Int, actualHeight: Int)
    case missingAlphaChannel
    case opaqueTopLeftCorner(alpha: Double)
    case missingCompanion(SheetID)
}

public final class AtlasCacheManager {
    private struct CacheEntry {
        let handle: AtlasResourceHandle
        var lastUsedAt: TimeInterval
    }

    public let idleEvictionSeconds: TimeInterval
    private let manifest: SequenceManifest
    private let backend: AtlasBackend
    private let clock: MonotonicClock
    private var cache: [SheetID: CacheEntry] = [:]
    private var activeSheets: Set<SheetID> = []
    private var failures: [SheetID: AtlasValidationFailure] = [:]

    public private(set) var loadCounts: [SheetID: Int] = [:]
    public private(set) var evictionCounts: [SheetID: Int] = [:]

    public init(
        manifest: SequenceManifest,
        backend: AtlasBackend,
        clock: MonotonicClock,
        idleEvictionSeconds: TimeInterval = 30
    ) {
        self.manifest = manifest
        self.backend = backend
        self.clock = clock
        self.idleEvictionSeconds = max(1, idleEvictionSeconds)
    }

    public func preloadResidentSheets() {
        for (id, spec) in manifest.sheets where spec.tier == .resident {
            _ = acquire(id)
        }
    }

    public func isLoaded(_ id: SheetID) -> Bool {
        cache[id] != nil
    }

    public func loadedSheets() -> Set<SheetID> {
        Set(cache.keys)
    }

    public func failure(for id: SheetID) -> AtlasValidationFailure? {
        failures[id]
    }

    public func setActiveSheets(_ sheets: Set<SheetID>) {
        let now = clock.now()
        for id in activeSheets where !sheets.contains(id) {
            if var entry = cache[id] {
                entry.lastUsedAt = now
                cache[id] = entry
            }
        }
        activeSheets = sheets
        for id in sheets {
            if var entry = cache[id] {
                entry.lastUsedAt = now
                cache[id] = entry
            }
        }
    }

    /// Checks whether a sheet (and its required companion, if any) can be used, loading on demand if needed.
    @discardableResult
    public func acquire(_ id: SheetID) -> AtlasResourceHandle? {
        guard let spec = manifest.sheetSpec(for: id) else {
            failures[id] = .missingManifestSpec
            return nil
        }

        if let companion = spec.requiredCompanion {
            guard acquire(companion) != nil else {
                failures[id] = .missingCompanion(companion)
                return nil
            }
        }

        let now = clock.now()
        if var existing = cache[id] {
            existing.lastUsedAt = now
            cache[id] = existing
            return existing.handle
        }

        guard let handle = backend.loadSheet(id: id, spec: spec) else {
            failures[id] = .loadFailed
            return nil
        }

        let meta = handle.metadata
        guard meta.pixelWidth == spec.pixelWidth, meta.pixelHeight == spec.pixelHeight else {
            failures[id] = .dimensionMismatch(
                expectedWidth: spec.pixelWidth,
                expectedHeight: spec.pixelHeight,
                actualWidth: meta.pixelWidth,
                actualHeight: meta.pixelHeight
            )
            return nil
        }
        guard meta.hasAlpha else {
            failures[id] = .missingAlphaChannel
            return nil
        }
        if spec.requiresTransparentCorner && meta.topLeftAlpha >= 0.1 {
            failures[id] = .opaqueTopLeftCorner(alpha: meta.topLeftAlpha)
            return nil
        }

        failures.removeValue(forKey: id)
        loadCounts[id, default: 0] += 1
        cache[id] = CacheEntry(handle: handle, lastUsedAt: now)
        return handle
    }

    /// Checks availability of a sheet without forcing permanent failure if not yet loaded; loads on demand to verify.
    public func isAvailable(_ id: SheetID) -> Bool {
        acquire(id) != nil
    }

    public func cachedHandle(for id: SheetID) -> AtlasResourceHandle? {
        cache[id]?.handle
    }

    @discardableResult
    public func evictExpired() -> [SheetID] {
        let now = clock.now()
        var evicted: [SheetID] = []
        for (id, entry) in cache {
            guard let spec = manifest.sheets[id], spec.tier == .onDemand else { continue }
            guard !activeSheets.contains(id) else { continue }
            if now - entry.lastUsedAt >= idleEvictionSeconds {
                cache.removeValue(forKey: id)
                evictionCounts[id, default: 0] += 1
                backend.didEvictSheet(id: id)
                evicted.append(id)
            }
        }
        return evicted
    }

    @discardableResult
    public func evictForMemoryPressure() -> [SheetID] {
        evictAllNonActiveOnDemand()
    }

    @discardableResult
    public func evictAllNonActiveOnDemand() -> [SheetID] {
        var evicted: [SheetID] = []
        for id in Array(cache.keys) {
            guard let spec = manifest.sheets[id], spec.tier == .onDemand else { continue }
            guard !activeSheets.contains(id) else { continue }
            cache.removeValue(forKey: id)
            evictionCounts[id, default: 0] += 1
            backend.didEvictSheet(id: id)
            evicted.append(id)
        }
        return evicted
    }

    public func nextEvictionDelay() -> TimeInterval? {
        let now = clock.now()
        var earliest: TimeInterval?
        for (id, entry) in cache {
            guard let spec = manifest.sheets[id], spec.tier == .onDemand else { continue }
            guard !activeSheets.contains(id) else { continue }
            let remaining = max(0, (entry.lastUsedAt + idleEvictionSeconds) - now)
            if let current = earliest {
                earliest = min(current, remaining)
            } else {
                earliest = remaining
            }
        }
        return earliest
    }
}
