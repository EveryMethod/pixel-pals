import Foundation

public final class PetRelationship {
    public enum Stage: Equatable {
        case initial
        case familiar
        case trusted
    }

    public struct Snapshot: Equatable {
        public let intimacyDays: Int
        public let daysTogether: Int
        public let stage: Stage
        public let didGrowToday: Bool
        public let canFeed: Bool

        public init(
            intimacyDays: Int,
            daysTogether: Int,
            stage: Stage,
            didGrowToday: Bool,
            canFeed: Bool
        ) {
            self.intimacyDays = intimacyDays
            self.daysTogether = daysTogether
            self.stage = stage
            self.didGrowToday = didGrowToday
            self.canFeed = canFeed
        }
    }

    public struct Update: Equatable {
        public let snapshot: Snapshot
        public let didGrow: Bool
        public let didAdvanceStage: Bool

        public init(snapshot: Snapshot, didGrow: Bool, didAdvanceStage: Bool) {
            self.snapshot = snapshot
            self.didGrow = didGrow
            self.didAdvanceStage = didAdvanceStage
        }
    }

    public struct State: Codable, Equatable {
        public let version: Int
        public let adoptedAt: Date
        public var intimacyDays: Int
        public var lastGrowthAt: Date?
        public var lastFedAt: Date?
        public var lastPromptAt: Date?
        public var showedFeedingGuide = false
        public var feedingPromptsEnabled = true
        public var invitationsEnabled = true
        public var showedInvitation = false
        public var lastInvitationAt: Date?

        public enum CodingKeys: String, CodingKey {
            case version, adoptedAt, intimacyDays, lastGrowthAt, lastFedAt, lastPromptAt
            case showedFeedingGuide, feedingPromptsEnabled
            case invitationsEnabled, showedInvitation, lastInvitationAt
        }

        public init(
            version: Int,
            adoptedAt: Date,
            intimacyDays: Int,
            lastGrowthAt: Date?,
            lastFedAt: Date? = nil,
            lastPromptAt: Date? = nil,
            showedFeedingGuide: Bool = false,
            feedingPromptsEnabled: Bool = true,
            invitationsEnabled: Bool = true,
            showedInvitation: Bool = false,
            lastInvitationAt: Date? = nil
        ) {
            self.version = version
            self.adoptedAt = adoptedAt
            self.intimacyDays = intimacyDays
            self.lastGrowthAt = lastGrowthAt
            self.lastFedAt = lastFedAt
            self.lastPromptAt = lastPromptAt
            self.showedFeedingGuide = showedFeedingGuide
            self.feedingPromptsEnabled = feedingPromptsEnabled
            self.invitationsEnabled = invitationsEnabled
            self.showedInvitation = showedInvitation
            self.lastInvitationAt = lastInvitationAt
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            version = try values.decode(Int.self, forKey: .version)
            adoptedAt = try values.decode(Date.self, forKey: .adoptedAt)
            intimacyDays = try values.decode(Int.self, forKey: .intimacyDays)
            lastGrowthAt = try values.decodeIfPresent(Date.self, forKey: .lastGrowthAt)
            // Optional care fields recover independently, preserving valid legacy relationships.
            lastFedAt = try? values.decode(Date.self, forKey: .lastFedAt)
            lastPromptAt = try? values.decode(Date.self, forKey: .lastPromptAt)
            if lastFedAt?.timeIntervalSinceReferenceDate.isFinite == false { lastFedAt = nil }
            if lastPromptAt?.timeIntervalSinceReferenceDate.isFinite == false { lastPromptAt = nil }
            showedFeedingGuide = (try? values.decode(Bool.self, forKey: .showedFeedingGuide)) ?? false
            feedingPromptsEnabled = (try? values.decode(Bool.self, forKey: .feedingPromptsEnabled)) ?? true
            invitationsEnabled = (try? values.decode(Bool.self, forKey: .invitationsEnabled)) ?? true
            showedInvitation = (try? values.decode(Bool.self, forKey: .showedInvitation)) ?? false
            lastInvitationAt = try? values.decode(Date.self, forKey: .lastInvitationAt)
            if lastInvitationAt?.timeIntervalSinceReferenceDate.isFinite == false { lastInvitationAt = nil }
        }
    }

    public static let stateKey = "relationship.v1"
    public static let backupKey = "relationship.invalid-backup"
    public static let feedingCooldownSeconds: TimeInterval = 14400

    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date
    private var state: State
    private let elapsed: () -> TimeInterval
    private var fullUntil: TimeInterval = 0

    public init(
        defaults: UserDefaults = .standard,
        calendar: Calendar = .autoupdatingCurrent,
        now: @escaping () -> Date = Date.init,
        elapsed: @escaping () -> TimeInterval = { SystemMonotonicClock.shared.now() }
    ) {
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        self.elapsed = elapsed
        let date = now()
        if let stored = defaults.object(forKey: Self.stateKey) {
            if let data = stored as? Data,
               let saved = try? PropertyListDecoder().decode(State.self, from: data),
               Self.isValid(saved) {
                state = saved
            } else {
                defaults.set(stored, forKey: Self.backupKey)
                state = State(version: 1, adoptedAt: date, intimacyDays: 0, lastGrowthAt: nil)
                persist()
            }
        } else {
            state = State(version: 1, adoptedAt: date, intimacyDays: 0, lastGrowthAt: nil)
            persist()
        }
        let remaining = state.lastFedAt.map {
            min(Self.feedingCooldownSeconds, max(0, Self.feedingCooldownSeconds - date.timeIntervalSince($0)))
        } ?? 0
        fullUntil = elapsed() + remaining
        if let lastFed = state.lastFedAt, lastFed > date {
            state.lastFedAt = date
            persist()
        }
    }

    public func snapshot() -> Snapshot {
        snapshot(at: now())
    }

    public var feedingPromptsEnabled: Bool {
        get { state.feedingPromptsEnabled }
        set { state.feedingPromptsEnabled = newValue; persist() }
    }

    public var invitationsEnabled: Bool {
        get { state.invitationsEnabled }
        set { state.invitationsEnabled = newValue; persist() }
    }

    public var remainingFeedingCooldown: TimeInterval {
        max(0, fullUntil - elapsed())
    }

    public var canInviteToday: Bool {
        invitationsEnabled && snapshot().stage == .trusted &&
            (state.lastInvitationAt.map {
                calendar.compare(now(), to: $0, toGranularity: .day) == .orderedDescending
            } ?? true)
    }

    // nil: not eligible; true: first introduction; false: recurring invitation.
    public func beginInvitation() -> Bool? {
        guard canInviteToday else { return nil }
        let first = !state.showedInvitation
        state.showedInvitation = true
        state.lastInvitationAt = now()
        persist()
        return first
    }

    public func consumeFeedingGuide() -> Bool {
        guard !state.showedFeedingGuide else { return false }
        state.showedFeedingGuide = true
        persist()
        return true
    }

    public func canPromptFeeding(visibleFor seconds: TimeInterval) -> Bool {
        guard seconds >= 600, feedingPromptsEnabled, snapshot().canFeed else { return false }
        let date = now()
        return state.lastPromptAt.map { calendar.compare(date, to: $0, toGranularity: .day) == .orderedDescending } ?? true
    }

    public func recordFeedingPrompt(visibleFor seconds: TimeInterval) -> Bool {
        guard canPromptFeeding(visibleFor: seconds) else { return false }
        state.lastPromptAt = now()
        persist()
        return true
    }

    public func completeFeeding() -> Update? {
        guard snapshot().canFeed else { return nil }
        state.lastFedAt = now()
        fullUntil = elapsed() + Self.feedingCooldownSeconds
        return recordCare()
    }

    public func recordPetting() -> Update { recordCare() }
    public func recordPlaying() -> Update { recordCare() }

    private func recordCare() -> Update {
        let date = now()
        let previousStage = stage(for: state.intimacyDays)
        let isLaterDay = state.lastGrowthAt.map {
            calendar.compare(date, to: $0, toGranularity: .day) == .orderedDescending
        } ?? true
        let didGrow = state.intimacyDays < Int.max && isLaterDay
        if didGrow {
            state.intimacyDays += 1
            state.lastGrowthAt = date
        }
        persist()
        let currentSnapshot = snapshot(at: date)
        return Update(
            snapshot: currentSnapshot,
            didGrow: didGrow,
            didAdvanceStage: didGrow && previousStage != currentSnapshot.stage
        )
    }

    private func snapshot(at date: Date) -> Snapshot {
        let adoptionDay = calendar.startOfDay(for: state.adoptedAt)
        let currentDay = calendar.startOfDay(for: date)
        let elapsedDays = calendar.dateComponents([.day], from: adoptionDay, to: currentDay).day ?? 0
        return Snapshot(
            intimacyDays: state.intimacyDays,
            daysTogether: max(1, elapsedDays + 1),
            stage: stage(for: state.intimacyDays),
            didGrowToday: state.lastGrowthAt.map { calendar.isDate($0, inSameDayAs: date) } ?? false,
            canFeed: elapsed() >= fullUntil
        )
    }

    private func stage(for intimacyDays: Int) -> Stage {
        switch intimacyDays {
        case 0...2: return .initial
        case 3...6: return .familiar
        default: return .trusted
        }
    }

    private static func isValid(_ state: State) -> Bool {
        state.version == 1
            && state.intimacyDays >= 0
            && state.adoptedAt.timeIntervalSinceReferenceDate.isFinite
            && (state.lastGrowthAt?.timeIntervalSinceReferenceDate.isFinite ?? true)
            && (state.intimacyDays == 0) == (state.lastGrowthAt == nil)
    }

    private func persist() {
        if let data = try? PropertyListEncoder().encode(state) {
            defaults.set(data, forKey: Self.stateKey)
        }
    }
}
