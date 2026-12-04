import Foundation
import Testing
@testable import PixelPalsCore

@Suite("PetRelationship Domain & Legacy Archive Compatibility")
struct RelationshipTests {
    @Test("Daily growth, stage progression, rollback, recovery, saturation, and timezone transition")
    func coreRelationshipLifecycle() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!
        let mono = FakeMonotonicClock(start: 0)
        let relationship = PetRelationship(defaults: defaults, calendar: calendar, now: { now }, elapsed: { mono.now() })

        let initial = relationship.snapshot()
        #expect(initial.daysTogether == 1)
        #expect(initial.intimacyDays == 0)
        #expect(initial.stage == .initial)
        #expect(!initial.didGrowToday)

        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!
        #expect(PetRelationship(defaults: defaults, calendar: calendar, now: { now }, elapsed: { mono.now() }).snapshot().daysTogether == 2)
        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!

        let first = relationship.recordPetting()
        #expect(first.didGrow)
        #expect(!first.didAdvanceStage)
        #expect(first.snapshot.intimacyDays == 1)
        #expect(first.snapshot.didGrowToday)

        now = now.addingTimeInterval(60)
        let repeated = relationship.recordPetting()
        #expect(!repeated.didGrow)
        #expect(!repeated.didAdvanceStage)
        #expect(repeated.snapshot.intimacyDays == 1)

        let restored = PetRelationship(defaults: defaults, calendar: calendar, now: { now }, elapsed: { mono.now() })
        let restoredSnap = restored.snapshot()
        #expect(restoredSnap.intimacyDays == 1)
        #expect(restoredSnap.daysTogether == 1)
        #expect(restoredSnap.stage == .initial)
        #expect(restoredSnap.didGrowToday)

        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!
        #expect(restored.snapshot().daysTogether == 2)
        let nextDay = restored.recordPetting()
        #expect(nextDay.didGrow)
        #expect(!nextDay.didAdvanceStage)
        #expect(nextDay.snapshot.intimacyDays == 2)
        #expect(nextDay.snapshot.daysTogether == 2)

        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 11, hour: 12))!
        let afterAbsence = restored.recordPetting()
        #expect(afterAbsence.snapshot.intimacyDays == 3)
        #expect(afterAbsence.snapshot.daysTogether == 5)
        #expect(afterAbsence.snapshot.stage == .familiar)
        #expect(afterAbsence.didAdvanceStage)

        for day in 12...14 {
            now = calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: 12))!
            let update = restored.recordPetting()
            #expect(update.didGrow && !update.didAdvanceStage)
        }
        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: 12))!
        let trusted = restored.recordPetting()
        #expect(trusted.snapshot.intimacyDays == 7)
        #expect(trusted.snapshot.stage == .trusted)
        #expect(trusted.didAdvanceStage)

        // Wall-clock rollback does not double-grow
        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 12))!
        let rolledBack = restored.recordPetting()
        #expect(!rolledBack.didGrow)
        #expect(rolledBack.snapshot.intimacyDays == 7)
        #expect(rolledBack.snapshot.daysTogether >= 1)

        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 16, hour: 12))!
        #expect(restored.recordPetting().snapshot.intimacyDays == 8)

        // Undecodable data backed up and reset cleanly
        let undecodable = Data([0x00, 0x01, 0x02])
        defaults.set(undecodable, forKey: PetRelationship.stateKey)
        now = calendar.date(from: DateComponents(year: 2026, month: 4, day: 1, hour: 12))!
        let recovered = PetRelationship(defaults: defaults, calendar: calendar, now: { now }, elapsed: { mono.now() })
        #expect(recovered.snapshot().intimacyDays == 0)
        #expect(defaults.data(forKey: PetRelationship.backupKey) == undecodable)
        #expect(recovered.recordPetting().snapshot.intimacyDays == 1)

        // Invalid semantic state (negative intimacyDays) backed up and reset
        let invalid = PetRelationship.State(version: 1, adoptedAt: now, intimacyDays: -1, lastGrowthAt: nil)
        let invalidData = try PropertyListEncoder().encode(invalid)
        defaults.set(invalidData, forKey: PetRelationship.stateKey)
        let recoveredInvalid = PetRelationship(defaults: defaults, calendar: calendar, now: { now }, elapsed: { mono.now() })
        #expect(recoveredInvalid.snapshot().intimacyDays == 0)
        #expect(defaults.data(forKey: PetRelationship.backupKey) == invalidData)

        // Unsupported version & wrong type
        let unsupported = PetRelationship.State(version: 2, adoptedAt: now, intimacyDays: 0, lastGrowthAt: nil)
        defaults.set(try PropertyListEncoder().encode(unsupported), forKey: PetRelationship.stateKey)
        #expect(PetRelationship(defaults: defaults, calendar: calendar, now: { now }, elapsed: { mono.now() }).snapshot().intimacyDays == 0)

        defaults.set("not relationship data", forKey: PetRelationship.stateKey)
        #expect(PetRelationship(defaults: defaults, calendar: calendar, now: { now }, elapsed: { mono.now() }).snapshot().intimacyDays == 0)
        #expect(defaults.string(forKey: PetRelationship.backupKey) == "not relationship data")

        // Int.max saturation
        let maxed = PetRelationship.State(
            version: 1,
            adoptedAt: now.addingTimeInterval(-86_400),
            intimacyDays: Int.max,
            lastGrowthAt: now.addingTimeInterval(-86_400)
        )
        defaults.set(try PropertyListEncoder().encode(maxed), forKey: PetRelationship.stateKey)
        let saturated = PetRelationship(defaults: defaults, calendar: calendar, now: { now }, elapsed: { mono.now() })
        let saturatedUpdate = saturated.recordPetting()
        #expect(!saturatedUpdate.didGrow)
        #expect(saturatedUpdate.snapshot.intimacyDays == Int.max)

        // Timezone transition (LA -> Honolulu)
        let (zoneDefaults, zoneSuite) = makeIsolatedDefaults()
        defer { zoneDefaults.removePersistentDomain(forName: zoneSuite) }
        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var zoneNow = losAngeles.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 23, minute: 30))!
        let westCoast = PetRelationship(defaults: zoneDefaults, calendar: losAngeles, now: { zoneNow }, elapsed: { mono.now() })
        #expect(westCoast.recordPetting().snapshot.intimacyDays == 1)

        var honolulu = Calendar(identifier: .gregorian)
        honolulu.timeZone = TimeZone(identifier: "Pacific/Honolulu")!
        let island = PetRelationship(defaults: zoneDefaults, calendar: honolulu, now: { zoneNow }, elapsed: { mono.now() })
        #expect(!island.recordPetting().didGrow)
        zoneNow = honolulu.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 0, minute: 30))!
        #expect(island.recordPetting().snapshot.intimacyDays == 2)
    }

    @Test("T08: Legacy archive missing optional care fields loads intact")
    func legacyArchiveWithoutOptionalFields() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let adopted = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 10))!
        let lastGrowth = calendar.date(from: DateComponents(year: 2026, month: 1, day: 4, hour: 10))!
        let now = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 10))!

        struct MinimalLegacyState: Encodable {
            let version: Int
            let adoptedAt: Date
            let intimacyDays: Int
            let lastGrowthAt: Date?
        }

        let legacyData = try PropertyListEncoder().encode(
            MinimalLegacyState(version: 1, adoptedAt: adopted, intimacyDays: 4, lastGrowthAt: lastGrowth)
        )
        defaults.set(legacyData, forKey: PetRelationship.stateKey)

        let mono = FakeMonotonicClock(start: 100)
        let relationship = PetRelationship(defaults: defaults, calendar: calendar, now: { now }, elapsed: { mono.now() })
        let snap = relationship.snapshot()
        #expect(snap.daysTogether == 5)
        #expect(snap.intimacyDays == 4)
        #expect(snap.stage == .familiar)
        #expect(!snap.didGrowToday)
        #expect(snap.canFeed)
        #expect(relationship.feedingPromptsEnabled)
        #expect(relationship.invitationsEnabled)
    }

    @Test("T07: Feeding cooldown uses monotonic clock and resists wall-clock jumps")
    func feedingCooldownIgnoresWallClockJump() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var wall = calendar.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 10))!
        let mono = FakeMonotonicClock(start: 1000)

        let relationship = PetRelationship(defaults: defaults, calendar: calendar, now: { wall }, elapsed: { mono.now() })
        #expect(relationship.snapshot().canFeed)

        let fed = relationship.completeFeeding()
        #expect(fed != nil)
        #expect(!relationship.snapshot().canFeed)

        // Jump wall clock forward by 10 hours, monotonic unchanged -> still full!
        wall = wall.addingTimeInterval(36000)
        #expect(!relationship.snapshot().canFeed)

        // Jump wall clock backward by 12 hours, advance monotonic past 4 hours -> hungry again!
        wall = wall.addingTimeInterval(-43200)
        mono.advance(by: PetRelationship.feedingCooldownSeconds + 1)
        #expect(relationship.snapshot().canFeed)
    }
}
