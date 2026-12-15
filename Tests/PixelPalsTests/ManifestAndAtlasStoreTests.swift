import Foundation
import Testing
@testable import PixelPalsCore

@Suite("SequenceManifest & AtlasCacheManager (T05, T06)")
struct ManifestAndAtlasStoreTests {
    @Test("Repository assets/sequences.json parses with zero validation errors and matches built-in expectations")
    func repositoryManifestIsValid() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let manifestURL = packageRoot.appendingPathComponent("assets/sequences.json")
        let manifest = SequenceManifest.load(from: manifestURL)

        #expect(manifest.globalError == nil)
        #expect(manifest.sheetErrors.isEmpty)
        #expect(manifest.validationErrors.isEmpty)
        #expect(manifest.sheets.count == SheetID.allCases.count)

        let feeding = try #require(manifest.feeding)
        #expect(feeding.feedingFrames.first == 0)
        #expect(feeding.feedingFrames.last == feeding.coreLast)
        let portions = feeding.feedingPortions
        #expect(portions.count == feeding.feedingFrames.count)
        #expect(portions.last == feeding.bites)
        #expect(zip(portions, portions.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(feeding.expectingFrames.first == 0)
        #expect(feeding.expectingFrames.last == 0)

        let idle = try #require(manifest.idle)
        #expect(idle.frames.count == 24)
        #expect(idle.ticks.count == 24)
    }

    @Test("T06: Partial manifest corruption degrades only affected action without breaking valid actions")
    func partialManifestCorruptionDegradesOnlyAffectedAction() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: packageRoot.appendingPathComponent("assets/sequences.json"))
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        // Corrupt lick frames with out-of-bounds index 999
        var lick = try #require(json["lick"] as? [String: Any])
        lick["frames"] = [0, 999]
        lick["ticks"] = [2, 2]
        json["lick"] = lick

        // Corrupt feeding foodOverlay destination out of canvas bounds
        var feeding = try #require(json["feeding"] as? [String: Any])
        var overlay = try #require(feeding["foodOverlay"] as? [String: Any])
        overlay["destX"] = 500
        feeding["foodOverlay"] = overlay
        json["feeding"] = feeding

        let mutatedData = try JSONSerialization.data(withJSONObject: json)
        let manifest = SequenceManifest.parse(data: mutatedData)

        #expect(manifest.globalError == nil)
        #expect(!manifest.isActionValid(.lick))
        #expect(!manifest.isActionValid(.feeding))
        #expect(manifest.isActionValid(.idle))
        #expect(manifest.isActionValid(.quiet))
        #expect(manifest.isActionValid(.petted))
        #expect(manifest.isActionValid(.wand))
    }

    @Test("T06: Missing or malformed manifest returns safe failure state")
    func missingOrMalformedManifestFailsSafely() {
        let missing = SequenceManifest.load(from: URL(fileURLWithPath: "/nonexistent/sequences.json"))
        #expect(missing.globalError != nil)
        #expect(!missing.isActionValid(.idle))

        let malformed = SequenceManifest.parse(data: Data("{ bad json".utf8))
        #expect(malformed.globalError != nil)
        #expect(!malformed.isActionValid(.feeding))
    }

    @Test("T05: Tiered residency preloads only resident sheets, evicts idle on-demand sheets, respects pins and memory pressure, and reloads seamlessly")
    func tieredResidencyAndEviction() {
        let clock = FakeMonotonicClock(start: 100)
        let backend = FakeAtlasBackend()
        let manager = AtlasCacheManager(
            manifest: .builtInDefault,
            backend: backend,
            clock: clock,
            idleEvictionSeconds: 30
        )

        manager.preloadResidentSheets()
        #expect(manager.loadedSheets() == [.idle, .gaze, .quiet])
        #expect(!manager.isLoaded(.feeding))
        #expect(!manager.isLoaded(.leisure))
        #expect(!manager.isLoaded(.invitation))
        #expect(!manager.isLoaded(.play))

        // On-demand load of feeding also acquires required companion feedingFood, only once per sheet
        #expect(manager.acquire(.feeding) != nil)
        #expect(manager.isLoaded(.feeding))
        #expect(manager.isLoaded(.feedingFood))
        #expect(backend.loadCalls[.feeding] == 1)
        #expect(backend.loadCalls[.feedingFood] == 1)

        // Repeated acquire reuses cached handle (no duplicate decode)
        #expect(manager.acquire(.feeding) != nil)
        #expect(backend.loadCalls[.feeding] == 1)

        // Pin active feeding sheets: idle time passing does NOT evict active sheets
        manager.setActiveSheets([.feeding, .feedingFood])
        clock.advance(by: 60)
        #expect(manager.evictExpired().isEmpty)
        #expect(manager.isLoaded(.feeding))

        // Unpin after action completes -> eviction countdown begins
        manager.setActiveSheets([])
        clock.advance(by: 20)
        #expect(manager.evictExpired().isEmpty)
        #expect(manager.isLoaded(.feeding))

        clock.advance(by: 11)
        let evicted = Set(manager.evictExpired())
        #expect(evicted == [.feeding, .feedingFood])
        #expect(!manager.isLoaded(.feeding))
        #expect(!manager.isLoaded(.feedingFood))
        // Resident sheets remain loaded
        #expect(manager.isLoaded(.idle))
        #expect(manager.isLoaded(.quiet))

        // Reload seamlessly
        #expect(manager.acquire(.feeding) != nil)
        #expect(backend.loadCalls[.feeding] == 2)

        // Memory pressure immediately evicts non-active on-demand sheets, preserves active & resident
        #expect(manager.acquire(.leisure) != nil)
        manager.setActiveSheets([.leisure])
        let pressureEvicted = Set(manager.evictForMemoryPressure())
        #expect(pressureEvicted == [.feeding, .feedingFood])
        #expect(manager.isLoaded(.leisure))
        #expect(manager.isLoaded(.idle))
    }

    @Test("T06: Dimension mismatch, missing alpha, or opaque corner rejects only invalid sheet")
    func sheetValidationFailures() {
        let clock = FakeMonotonicClock(start: 0)
        let backend = FakeAtlasBackend()
        backend.overrides[.leisure] = AtlasImageMetadata(pixelWidth: 100, pixelHeight: 100, hasAlpha: true, topLeftAlpha: 0)
        backend.overrides[.invitation] = AtlasImageMetadata(pixelWidth: 1920, pixelHeight: 2560, hasAlpha: false, topLeftAlpha: 0)
        backend.overrides[.play] = AtlasImageMetadata(pixelWidth: 1536, pixelHeight: 1280, hasAlpha: true, topLeftAlpha: 0.9)
        backend.failSheets.insert(.feedingFood)

        let manager = AtlasCacheManager(manifest: .builtInDefault, backend: backend, clock: clock)
        #expect(manager.acquire(.idle) != nil)
        #expect(manager.acquire(.leisure) == nil)
        #expect(manager.failure(for: .leisure) == .dimensionMismatch(expectedWidth: 1536, expectedHeight: 8192, actualWidth: 100, actualHeight: 100))
        #expect(manager.acquire(.invitation) == nil)
        #expect(manager.failure(for: .invitation) == .missingAlphaChannel)
        #expect(manager.acquire(.play) == nil)
        #expect(manager.failure(for: .play) == .opaqueTopLeftCorner(alpha: 0.9))
        // Missing companion disables feeding cleanly
        #expect(manager.acquire(.feeding) == nil)
        #expect(manager.failure(for: .feeding) == .missingCompanion(.feedingFood))
    }
}
