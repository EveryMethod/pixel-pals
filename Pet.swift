import AppKit

private let clockOrigin = ContinuousClock.now
private func elapsedSeconds() -> TimeInterval {
    let duration = clockOrigin.duration(to: .now).components
    return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
}

private let sheetURL = Bundle.main.url(forResource: "idle", withExtension: "png")!
private let sheet = NSImage(contentsOf: sheetURL)!
private let idleBitmap = NSBitmapImageRep(data: try! Data(contentsOf: sheetURL))!
private let pettedSheet = NSImage(contentsOf: Bundle.main.url(forResource: "petted", withExtension: "png")!)!
private let lickURL = Bundle.main.url(forResource: "lick", withExtension: "png")!
private let lickSheet = NSImage(contentsOf: lickURL)!
private let lickBitmap = NSBitmapImageRep(data: try! Data(contentsOf: lickURL))!
private let nuzzleURL = Bundle.main.url(forResource: "nuzzle", withExtension: "png")!
private let nuzzleSheet = NSImage(contentsOf: nuzzleURL)!
private let nuzzleBitmap = NSBitmapImageRep(data: try! Data(contentsOf: nuzzleURL))!
private let pettedBitmap = NSBitmapImageRep(data: try! Data(contentsOf: Bundle.main.url(forResource: "petted", withExtension: "png")!))!
private let idleX: [CGFloat] = [0, 256, 512, 768, 1024, 1280, 1536]
private let idleY: [CGFloat] = (0...9).map { CGFloat($0 * 256) }
private let lickX: [CGFloat] = [0, 256, 512, 768, 1024, 1280, 1536]
private let lickY: [CGFloat] = [0, 256, 512, 768, 1024, 1280]
private let pettedX: [CGFloat] = [0, 256, 512, 768, 1024, 1280, 1536]
private let pettedY: [CGFloat] = [0, 256, 512, 768, 1024, 1280]
private let lickTicks = [4, 4, 4, 4, 4, 4, 4, 4, 2, 2, 2, 2, 2, 2, 2, 2, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3]
// Ease into and out of a glance; return a little faster without changing poses.
private let idleGlanceTicks = [4, 2, 2, 2, 1, 1, 1, 1, 1, 2, 2, 2, 4,
                               4, 2, 2, 1, 1, 1, 1, 1, 1, 2, 2, 2, 3]
private let idleTicks = idleGlanceTicks + idleGlanceTicks
private let pettedTicks = [3, 3, 3, 3, 3, 2, 2, 2, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 2, 2, 2, 3, 3, 3, 3, 3, 3]
private let nuzzleTicks = [3, 3, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 3, 3, 4, 4, 4]
// A missing feeding resource disables only feeding, not the existing pet.
private let feedingBitmap: NSBitmapImageRep? = {
    guard let url = Bundle.main.url(forResource: "feeding", withExtension: "png"),
          let data = try? Data(contentsOf: url), let bitmap = NSBitmapImageRep(data: data),
          bitmap.pixelsWide == 1536, bitmap.pixelsHigh == 1280,
          bitmap.hasAlpha, (bitmap.colorAt(x: 0, y: 0)?.alphaComponent ?? 1) < 0.1 else { return nil }
    return bitmap
}()
private let feedingSheet: NSImage? = {
    guard feedingBitmap != nil,
          let url = Bundle.main.url(forResource: "feeding", withExtension: "png") else { return nil }
    let image = NSImage(contentsOf: url)
    image?.size = NSSize(width: 1536, height: 1280)
    return image
}()
private let invitationBitmap: NSBitmapImageRep? = {
    guard let url = Bundle.main.url(forResource: "invitation", withExtension: "png"),
          let data = try? Data(contentsOf: url), let bitmap = NSBitmapImageRep(data: data),
          bitmap.pixelsWide == 1920, bitmap.pixelsHigh == 1600,
          bitmap.hasAlpha, (bitmap.colorAt(x: 0, y: 0)?.alphaComponent ?? 1) < 0.1 else { return nil }
    return bitmap
}()
private let invitationSheet: NSImage? = {
    guard let bitmap = invitationBitmap else { return nil }
    let image = NSImage(size: NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
    image.addRepresentation(bitmap)
    return image
}()

// ponytail: one interaction with two outcomes; no general animation state machine.
private struct InvitationAction {
    enum Phase { case preparing, inviting, finishing, returningEarly, finished }
    private(set) var phase: Phase = .preparing
    private var elapsed: TimeInterval = 0
    private var finishIndex = 0
    private(set) var responded = false
    var acceptsResponse: Bool { !responded && (phase == .preparing || phase == .inviting) }
    var frame: Int {
        switch phase {
        case .preparing:
            if elapsed < 0.11 { 0 }
            else if elapsed < 0.22 { 1 }
            else { min(8, 1 + Int(elapsed / 0.22)) }
        case .inviting: [8, 9, 10, 11, 12, 11, 10, 9][Int(elapsed / 0.25) % 8]
        case .finishing, .returningEarly, .finished: finishIndex
        }
    }
    mutating func respond() -> Bool {
        guard acceptsResponse else { return false }
        responded = true
        beginFinishing()
        return true
    }
    mutating func cancel() {
        guard !responded, phase == .preparing || phase == .inviting else { return }
        finishIndex = frame
        phase = finishIndex == 0 ? .finished : .returningEarly
        elapsed = 0
    }
    private mutating func beginFinishing() {
        finishIndex = frame
        phase = .finishing
        elapsed = 0
    }
    mutating func advance(_ seconds: TimeInterval) {
        guard phase != .finished else { return }
        elapsed += max(0, seconds)
        while true {
            switch phase {
            case .preparing:
                guard elapsed >= 1.76 else { return }
                elapsed -= 1.76
                phase = .inviting
            case .inviting:
                guard elapsed >= 8 else { return }
                elapsed -= 8
                finishIndex = 9
                phase = .finishing
            case .finishing:
                let duration: TimeInterval = finishIndex < 13 ? (responded ? 0.12 : 0.25)
                    : finishIndex < 17 ? (responded ? 0.32 : 0.4) : 0.16
                guard elapsed >= duration else { return }
                elapsed -= duration
                if finishIndex == 27 { phase = .finished; return }
                finishIndex += 1
            case .returningEarly:
                guard elapsed >= 0.16 else { return }
                elapsed -= 0.16
                if finishIndex == 0 { phase = .finished; return }
                finishIndex -= 1
            case .finished: return
            }
        }
    }

    static func runChecks() {
        for path in 0..<2 {
            var action = InvitationAction()
            if path == 0 { precondition(action.respond()) }
            var visited = Set<Int>()
            for _ in 0..<300 {
                visited.insert(action.frame)
                if action.phase == .finished { break }
                action.advance(0.05)
            }
            precondition(action.phase == .finished && visited == Set(0...27))
        }
        for time in [0.0, 0.88, 2.76, 7.51] {
            var action = InvitationAction()
            action.advance(time)
            var previous = action.frame
            action.cancel()
            for _ in 0..<50 {
                precondition(action.frame <= previous)
                previous = action.frame
                if action.phase == .finished { break }
                action.advance(0.05)
            }
            precondition(action.phase == .finished && action.frame == 0)
        }
        var respondedDuringPreparation = InvitationAction()
        respondedDuringPreparation.advance(0.66)
        let start = respondedDuringPreparation.frame
        precondition(respondedDuringPreparation.respond() && respondedDuringPreparation.frame == start)
        respondedDuringPreparation.advance(0.12)
        precondition(respondedDuringPreparation.frame == start + 1)
    }
}

private let expectingFrames = [0, 1, 2, 3, 4, 5, 6, 5, 4, 3, 2, 1, 0]
private let frameCount = idleTicks.count
private func nextIdleTime(after date: Date) -> Date {
    date.addingTimeInterval(.random(in: 10...15))
}
private func isPetGesture(_ elapsed: TimeInterval, _ distance: CGFloat) -> Bool {
    elapsed >= 0.6 || (elapsed >= 0.25 && distance >= 16 && Double(distance) / elapsed <= 120)
}

private final class PetRelationship {
    enum Stage: Equatable {
        case initial
        case familiar
        case trusted
    }

    struct Snapshot {
        let intimacyDays: Int
        let daysTogether: Int
        let stage: Stage
        let didGrowToday: Bool
        let canFeed: Bool
    }

    struct Update {
        let snapshot: Snapshot
        let didGrow: Bool
        let didAdvanceStage: Bool
    }

    private struct State: Codable {
        let version: Int
        let adoptedAt: Date
        var intimacyDays: Int
        var lastGrowthAt: Date?
        var lastFedAt: Date?
        var lastPromptAt: Date?
        var showedFeedingGuide = false
        var feedingPromptsEnabled = true
        var invitationsEnabled = true
        var showedInvitation = false
        var lastInvitationAt: Date?

        enum CodingKeys: String, CodingKey {
            case version, adoptedAt, intimacyDays, lastGrowthAt, lastFedAt, lastPromptAt
            case showedFeedingGuide, feedingPromptsEnabled
            case invitationsEnabled, showedInvitation, lastInvitationAt
        }

        init(version: Int, adoptedAt: Date, intimacyDays: Int, lastGrowthAt: Date?) {
            self.version = version
            self.adoptedAt = adoptedAt
            self.intimacyDays = intimacyDays
            self.lastGrowthAt = lastGrowthAt
        }

        init(from decoder: Decoder) throws {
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

    private static let stateKey = "relationship.v1"
    private static let backupKey = "relationship.invalid-backup"
    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date
    private var state: State
    private let elapsed: () -> TimeInterval
    private var fullUntil: TimeInterval = 0

    init(defaults: UserDefaults = .standard,
         calendar: Calendar = .autoupdatingCurrent,
         now: @escaping () -> Date = Date.init,
         elapsed: @escaping () -> TimeInterval = elapsedSeconds) {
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
        let remaining = state.lastFedAt.map { min(14400, max(0, 14400 - date.timeIntervalSince($0))) } ?? 0
        fullUntil = elapsed() + remaining
        if let lastFed = state.lastFedAt, lastFed > date {
            state.lastFedAt = date
            persist()
        }
    }

    func snapshot() -> Snapshot {
        snapshot(at: now())
    }

    var feedingPromptsEnabled: Bool {
        get { state.feedingPromptsEnabled }
        set { state.feedingPromptsEnabled = newValue; persist() }
    }

    var invitationsEnabled: Bool {
        get { state.invitationsEnabled }
        set { state.invitationsEnabled = newValue; persist() }
    }

    var canInviteToday: Bool {
        invitationsEnabled && snapshot().stage == .trusted &&
            (state.lastInvitationAt.map {
                calendar.compare(now(), to: $0, toGranularity: .day) == .orderedDescending
            } ?? true)
    }

    // nil: not eligible; true: first introduction; false: recurring invitation.
    func beginInvitation() -> Bool? {
        guard canInviteToday else { return nil }
        let first = !state.showedInvitation
        state.showedInvitation = true
        state.lastInvitationAt = now()
        persist()
        return first
    }

    func consumeFeedingGuide() -> Bool {
        guard !state.showedFeedingGuide else { return false }
        state.showedFeedingGuide = true
        persist()
        return true
    }

    func recordFeedingPrompt(visibleFor seconds: TimeInterval) -> Bool {
        guard seconds >= 600, feedingPromptsEnabled, snapshot().canFeed else { return false }
        let date = now()
        guard state.lastPromptAt.map({ calendar.compare(date, to: $0, toGranularity: .day) == .orderedDescending }) ?? true else { return false }
        state.lastPromptAt = date
        persist()
        return true
    }

    func completeFeeding() -> Update? {
        guard snapshot().canFeed else { return nil }
        state.lastFedAt = now()
        fullUntil = elapsed() + 14400
        return recordCare()
    }

    func recordPetting() -> Update { recordCare() }
    func recordPlaying() -> Update { recordCare() }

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
        case 0...2: .initial
        case 3...6: .familiar
        default: .trusted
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

private final class PetView: NSView {
    var onClick: (() -> Void)?
    var onPet: (() -> Void)?
    var playPose: Int? { didSet { needsDisplay = true } }
    var frameIndex = 0 { didSet { needsDisplay = true } }
    var reactionIndex: Int? { didSet { needsDisplay = true } }
    var nuzzleIndex: Int? { didSet { needsDisplay = true } }
    var lickIndex: Int? { didSet { needsDisplay = true } }
    var feedingIndex: Int? { didSet { needsDisplay = true } }
    var acceptsInvitationResponse = false
    var invitationIndex: Int? { didSet { needsDisplay = true } }
    var expectingIndex: Int? { didSet { needsDisplay = true } }
    var bounceUntil = Date.distantPast
    private var pressStarted: Date?
    private var previousPoint = NSPoint.zero
    private var distance: CGFloat = 0

    private var sprite: (image: NSImage, bitmap: NSBitmapImageRep, index: Int, columns: Int) {
        if let index = playPose, let image = wandSheet, let bitmap = wandBitmap {
            if index == 0 || index == 6 { return (sheet, idleBitmap, 0, 6) }
            return (image, bitmap, index, 6)
        }
        if let index = invitationIndex, let image = invitationSheet, let bitmap = invitationBitmap {
            return (image, bitmap, index, 6)
        }
        if let index = expectingIndex.map({ expectingFrames[$0] }) ?? feedingIndex,
           let image = feedingSheet, let bitmap = feedingBitmap {
            // Share the neutral pose with every other action instead of redrawing the cat at the seam.
            if index == 0 || index == 29 { return (sheet, idleBitmap, 0, 6) }
            return (image, bitmap, index, 6)
        }
        if let index = reactionIndex { return (pettedSheet, pettedBitmap, index, 6) }
        if let index = nuzzleIndex { return (nuzzleSheet, nuzzleBitmap, index, 6) }
        if let index = lickIndex { return (lickSheet, lickBitmap, index, 6) }
        return (sheet, idleBitmap, frameIndex, 6)
    }

    override func draw(_ dirtyRect: NSRect) {
        let current = sprite
        let size = current.bitmap.pixelsWide / current.columns
        let source = NSRect(x: current.index % current.columns * size,
                            y: current.bitmap.pixelsHigh - (current.index / current.columns + 1) * size,
                            width: size, height: size)
        NSGraphicsContext.current?.imageInterpolation = .high
        current.image.draw(in: drawingRect.offsetBy(dx: 0, dy: Date() < bounceUntil ? 6 : 0),
                           from: source, operation: .sourceOver, fraction: 1)
    }

    private var drawingRect: NSRect {
        // The wider canvas lets a reclined cat keep its seated scale without clipping its tail.
        if invitationIndex != nil { return NSRect(x: (bounds.width - 180) / 2, y: -9, width: 180, height: 180) }
        return NSRect(x: (bounds.width - 144) / 2, y: 0, width: 144, height: 144)
    }

    func isOnCat(_ point: NSPoint) -> Bool {
        let point = NSPoint(x: point.x, y: point.y - (Date() < bounceUntil ? 6 : 0))
        guard bounds.contains(point), drawingRect.contains(point) else { return false }
        let current = sprite
        let size = current.bitmap.pixelsWide / current.columns
        let x = current.index % current.columns * size + min(size - 1, Int((point.x - drawingRect.minX) / drawingRect.width * CGFloat(size)))
        let y = current.index / current.columns * size + min(size - 1, Int((1 - (point.y - drawingRect.minY) / drawingRect.height) * CGFloat(size)))
        return (current.bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.15
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard isOnCat(point) else { return }
        pressStarted = Date()
        previousPoint = point
        distance = 0
    }

    override func mouseDragged(with event: NSEvent) {
        guard let started = pressStarted else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard isOnCat(point) else { pressStarted = nil; return }
        distance += hypot(point.x - previousPoint.x, point.y - previousPoint.y)
        previousPoint = point
        let elapsed = Date().timeIntervalSince(started)
        if distance >= 16 && elapsed < 0.2 { pressStarted = nil; return }
        if isPetGesture(elapsed, distance) { triggerPet() }
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressStarted = nil }
        guard let started = pressStarted, isOnCat(convert(event.locationInWindow, from: nil)) else { return }
        if isPetGesture(Date().timeIntervalSince(started), distance) {
            triggerPet()
        } else if distance < 8 {
            onClick?()
        }
    }

    func cancelGesture() { pressStarted = nil }

    func checkLongPress() {
        if let started = pressStarted, Date().timeIntervalSince(started) >= 0.6 { triggerPet() }
    }

    private func triggerPet() {
        pressStarted = nil
        onPet?()
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { acceptsInvitationResponse ? "猫咪，长按或轻抚回应亲近邀请" : "长按或轻抚，摸摸猫咪" }
    override func accessibilityPerformPress() -> Bool { onPet?(); return true }
}

private final class PetApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let panel = PetPanel(
        contentRect: NSRect(x: 0, y: 0, width: 180, height: 144),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    private let feedbackPanel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 220, height: 44),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    private let feedbackLabel = NSTextField(labelWithString: "")
    private let pet = PetView(frame: NSRect(x: 0, y: 0, width: 180, height: 144))
    private let relationship: PetRelationship
    private let feedingPanel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 220, height: 32),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    private let feedingButton = NSButton(title: "喂食", target: nil, action: nil)
    private let playButton = NSButton(title: "玩一会儿", target: nil, action: nil)
    private var playHelpItem: NSMenuItem!
    private var playItem: NSMenuItem!
    private let wandView = WandView(frame: NSRect(x: 0, y: 0, width: 180, height: 144))
    private var play: WandAction?
    private var pendingPlay = false
    private var announcedGrab = false
    private var feedingItem: NSMenuItem!
    private var promptItem: NSMenuItem!
    private var pendingFeeding = false
    private var visibleSince = elapsedSeconds()
    private var guideUntil: TimeInterval = 0
    private var sleeping = false
    private var invitation: InvitationAction?
    private var invitationItem: NSMenuItem!
    private var invitationPromptItem: NSMenuItem!
    private var invitationUnavailable = false
    private var invitationDue: TimeInterval
    private var feedbackUntil: TimeInterval = 0
    private var lastInvitationTick: TimeInterval
    private let elapsed: () -> TimeInterval
    private let invitationDelay: () -> TimeInterval

    init(relationship: PetRelationship = PetRelationship(),
         elapsed: @escaping () -> TimeInterval = elapsedSeconds,
         invitationDelay: @escaping () -> TimeInterval = { .random(in: 1800...3600) }) {
        self.relationship = relationship
        self.elapsed = elapsed
        self.invitationDelay = invitationDelay
        invitationDue = elapsed() + invitationDelay()
        lastInvitationTick = elapsed()
        super.init()
    }
    private var statusItem: NSStatusItem!
    private var relationshipItem: NSMenuItem!
    private var todayItem: NSMenuItem!
    private var visibilityItem: NSMenuItem!
    private var idlePlaying = true
    private var nextActionIsLick = true
    private var nextNuzzleAt = Date().addingTimeInterval(180)
    private var nextIdleAt = Date.distantFuture
    private var pendingPetting = false
    private var animationTick = 0
    private var timer: Timer?
    private var feedbackGeneration = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.title = "Pixel Pals"
        panel.contentView!.addSubview(pet)
        pet.setAccessibilityElement(true)
        feedbackPanel.isOpaque = false
        feedbackPanel.backgroundColor = .clear
        feedbackPanel.hasShadow = false
        feedbackPanel.level = .floating
        feedbackPanel.collectionBehavior = panel.collectionBehavior
        feedbackPanel.ignoresMouseEvents = true
        feedbackLabel.frame = feedbackPanel.contentView!.bounds.insetBy(dx: 4, dy: 2)
        feedbackLabel.autoresizingMask = [.width, .height]
        feedbackLabel.alignment = .center
        feedbackLabel.font = .systemFont(ofSize: 12, weight: .medium)
        feedbackLabel.maximumNumberOfLines = 2
        feedbackLabel.lineBreakMode = .byWordWrapping
        feedbackLabel.textColor = .white
        feedbackLabel.drawsBackground = true
        feedbackLabel.backgroundColor = NSColor.black.withAlphaComponent(0.72)
        feedbackLabel.wantsLayer = true
        feedbackLabel.layer?.cornerRadius = 6
        feedbackLabel.layer?.masksToBounds = true
        feedbackLabel.setAccessibilityElement(false)
        feedbackPanel.contentView = feedbackLabel
        feedingPanel.isOpaque = false
        feedingPanel.backgroundColor = .clear
        feedingPanel.hasShadow = false
        feedingPanel.level = .floating
        feedingPanel.collectionBehavior = panel.collectionBehavior
        feedingButton.frame = NSRect(x: 0, y: 0, width: 100, height: 32)
        feedingButton.bezelStyle = .rounded
        feedingButton.target = self
        feedingButton.action = #selector(requestFeeding)
        feedingButton.setAccessibilityLabel("喂食")
        feedingPanel.title = "喂食"
        feedingPanel.contentView!.addSubview(feedingButton)
        playButton.frame = NSRect(x: 104, y: 0, width: 116, height: 32)
        playButton.bezelStyle = .rounded
        playButton.target = self
        playButton.action = #selector(requestPlay)
        feedingPanel.contentView!.addSubview(playButton)
        wandView.isHidden = true
        wandView.setAccessibilityElement(true)
        panel.contentView!.addSubview(wandView)
        wandView.onMove = { [weak self] point in self?.moveToy(to: point) }
        wandView.onEnd = { [weak self] in self?.endPlay() }
        pet.onClick = { [weak self] in
            guard let self else { return }
            guard !self.playInProgress else { self.showFeedback("请先结束玩耍"); return }
            guard !self.pendingFeeding && self.pet.feedingIndex == nil else {
                self.showFeedback("正在吃饭")
                return
            }
            if self.invitation != nil {
                self.showFeedback(self.invitation?.acceptsResponse == true ? "可以长按或轻抚回应" : "稍等一下…")
                return
            }
            self.pet.bounceUntil = Date().addingTimeInterval(0.7)
            self.pet.needsDisplay = true
        }
        pet.onPet = { [weak self] in
            guard let self else { return }
            guard self.panel.isVisible, !self.sleeping else { return }
            guard !self.playInProgress else { self.showFeedback("请先结束玩耍"); return }
            if self.invitation?.acceptsResponse == true { self.respondToInvitation(); return }
            if self.invitation?.responded == true { self.showFeedback("稍等一下…"); return }
            guard !self.pendingFeeding && self.pet.feedingIndex == nil && !self.pendingPetting else {
                self.showFeedback("稍等一下…")
                return
            }
            self.pet.bounceUntil = .distantPast
            if self.pet.reactionIndex == nil {
                if self.invitation != nil || self.pet.expectingIndex != nil || self.pet.lickIndex != nil || self.pet.nuzzleIndex != nil || (self.idlePlaying && self.pet.frameIndex > 0) {
                    self.pendingPetting = true
                } else {
                    self.startPetting()
                }
            }
            self.applyCareUpdate(self.relationship.recordPetting())
        }
        placeAtScreenEdge()
        panel.orderFrontRegardless()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.title = "✿"
        statusItem.button?.toolTip = "Pixel Pal"
        let menu = NSMenu()
        relationshipItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        relationshipItem.isEnabled = false
        menu.addItem(relationshipItem)
        todayItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        todayItem.isEnabled = false
        menu.addItem(todayItem)
        menu.addItem(.separator())
        menu.autoenablesItems = false
        feedingItem = NSMenuItem(title: "喂食", action: #selector(requestFeeding), keyEquivalent: "")
        feedingItem.target = self
        menu.addItem(feedingItem)
        playItem = NSMenuItem(title: "玩一会儿", action: #selector(requestPlay), keyEquivalent: "")
        playItem.target = self
        menu.addItem(playItem)
        playHelpItem = NSMenuItem(title: "怎么玩逗猫棒", action: #selector(showPlayHelp), keyEquivalent: "")
        playHelpItem.target = self
        menu.addItem(playHelpItem)
        promptItem = NSMenuItem(title: "主动讨食提示", action: #selector(toggleFeedingPrompts), keyEquivalent: "")
        promptItem.target = self
        menu.addItem(promptItem)
        invitationItem = NSMenuItem(title: "回应亲近邀请", action: #selector(respondToInvitation), keyEquivalent: "")
        invitationItem.target = self
        menu.addItem(invitationItem)
        invitationPromptItem = NSMenuItem(title: "主动亲近邀请", action: #selector(toggleInvitations), keyEquivalent: "")
        invitationPromptItem.target = self
        menu.addItem(invitationPromptItem)
        menu.addItem(.separator())
        visibilityItem = NSMenuItem(title: "隐藏猫咪", action: #selector(toggleVisibility), keyEquivalent: "")
        visibilityItem.target = self
        menu.addItem(visibilityItem)
        let quitItem = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        menu.delegate = self
        statusItem.menu = menu
        refreshRelationshipMenu(relationship.snapshot())
        if relationship.consumeFeedingGuide() {
            guideUntil = elapsedSeconds() + 8
            showFeedback("可以喂食，也可以长按或轻抚摸摸它", for: 8)
        }
        refreshFeedingControls()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)

        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private var playInProgress: Bool { pendingPlay || play != nil }

    @objc private func showPlayHelp() {
        showFeedback("拖动或用方向键移动，靠近猫爪停住；Esc 结束", for: 8)
    }

    @objc private func requestPlay() {
        if playInProgress { endPlay(); return }
        guard panel.isVisible, !sleeping else { return }
        guard !pendingFeeding, pet.feedingIndex == nil, !pendingPetting,
              pet.reactionIndex == nil, invitation?.responded != true else {
            showFeedback("稍等一下，正在照料"); return
        }
        guard wandSheet != nil else { showFeedback("玩耍动作暂时不可用，仍可以喂食或摸摸"); return }
        pet.cancelGesture()
        pet.bounceUntil = .distantPast
        pendingPlay = true
        invitation?.cancel()
        pet.invitationIndex = invitation?.frame
        if !hasActiveAction { startPlay() }
        refreshFeedingControls()
    }

    private func startPlay() {
        pendingPlay = false
        play = WandAction()
        announcedGrab = false
        pet.setAccessibilityElement(false)
        wandView.isHidden = false
        wandView.action = play
        panel.allowsPlayFocus = true
        panel.makeKey()
        panel.makeFirstResponder(wandView)
        showFeedback("移动玩具靠近猫爪，停住试试；Esc 结束", for: 5)
        lastInvitationTick = elapsed()
        refreshFeedingControls()
    }

    private func moveToy(to point: NSPoint) {
        play?.move(to: point)
        wandView.action = play
        if play?.canGrab == true && !announcedGrab {
            announcedGrab = true
            showFeedback("停住，让它抓住试试", for: 2)
        }
    }

    @objc private func endPlay() {
        pendingPlay = false
        play?.cancel()
        if play == nil { refreshFeedingControls() }
    }

    private func clearPlay() {
        let wasPlaying = play != nil
        pendingPlay = false
        play = nil
        pet.playPose = nil
        wandView.action = nil
        wandView.isHidden = true
        pet.setAccessibilityElement(true)
        if wasPlaying {
            pet.frameIndex = 0
            panel.makeFirstResponder(nil)
            panel.resignKey()
            panel.allowsPlayFocus = false
            finishAction()
        }
    }

    private func advancePlay(_ seconds: TimeInterval) {
        let hadSucceeded = play?.succeeded == true
        play?.advance(seconds)
        if play?.succeeded == true && !hadSucceeded {
            let update = relationship.recordPlaying()
            applyCareUpdate(update)
            if !update.didGrow { showFeedback("抓住啦，玩得真开心！") }
        }
        guard let current = play else { return }
        pet.playPose = current.pose
        // Existing gaze frames return to neutral before the dedicated reaching track begins.
        pet.frameIndex = current.gaze < 0 ? 26 + Int(-current.gaze) : Int(current.gaze)
        wandView.action = current
        if current.isFinished {
            clearPlay()
            showFeedback(current.succeeded ? "玩耍结束，继续陪着你" : "玩耍结束，想玩时再来", for: 2)
            refreshFeedingControls()
        }
    }

    private func restartInvitationWait() {
        invitationDue = elapsed() + invitationDelay()
        lastInvitationTick = elapsed()
    }

    private func startInvitation() {
        guard !invitationUnavailable, relationship.canInviteToday else { return }
        guard invitationSheet != nil else {
            invitationUnavailable = true
            showFeedback("亲近动作暂时不可用，仍可以摸摸或喂食", for: 3)
            return
        }
        guard let first = relationship.beginInvitation() else { return }
        invitation = InvitationAction()
        pet.invitationIndex = 0
        pet.bounceUntil = .distantPast
        lastInvitationTick = elapsed()
        showFeedback(first ? "它开始主动找你亲近了，可以轻抚回应" : "它想和你亲近，可以轻抚回应", for: 4)
        refreshFeedingControls()
    }

    @objc private func respondToInvitation() {
        guard !playInProgress, panel.isVisible, !sleeping, !pendingFeeding,
              invitation?.respond() == true else { return }
        pet.cancelGesture()
        pet.invitationIndex = invitation?.frame
        let update = relationship.recordPetting()
        applyCareUpdate(update)
        if !update.didGrow { showFeedback("它很喜欢你的回应") }
        refreshFeedingControls()
    }

    @objc private func toggleInvitations() {
        relationship.invitationsEnabled.toggle()
        restartInvitationWait()
        if !relationship.invitationsEnabled {
            invitation?.cancel()
            pet.invitationIndex = invitation?.frame
        }
        refreshFeedingControls()
    }

    private func startPetting() {
        pendingPetting = false
        pet.lickIndex = nil
        pet.nuzzleIndex = nil
        idlePlaying = false
        pet.reactionIndex = 0
        animationTick = 0
    }

    private func startNuzzle() {
        pet.reactionIndex = nil
        pet.lickIndex = nil
        pet.bounceUntil = .distantPast
        idlePlaying = false
        pet.nuzzleIndex = 0
        animationTick = 0
        nextNuzzleAt = Date().addingTimeInterval(.random(in: 180...300))
    }

    @objc private func requestFeeding() {
        guard panel.isVisible, !sleeping else { return }
        guard !playInProgress else { showFeedback("请先结束玩耍"); return }
        guard !pendingFeeding, pet.feedingIndex == nil, !pendingPetting, invitation?.responded != true else {
            showFeedback("稍等一下…")
            return
        }
        guard feedingSheet != nil else {
            showFeedback("暂时无法喂食，请稍后重试", for: 3)
            return
        }
        guard relationship.snapshot().canFeed else { showFeedback("已经吃饱了"); return }
        pet.cancelGesture()
        pendingFeeding = true
        invitation?.cancel()
        pet.invitationIndex = invitation?.frame
        guideUntil = 0
        refreshFeedingControls()
        if !hasActiveAction { startFeeding() }
    }

    private var hasActiveAction: Bool {
        play != nil || invitation != nil || idlePlaying || pet.reactionIndex != nil || pet.lickIndex != nil || pet.nuzzleIndex != nil || pet.feedingIndex != nil || pet.expectingIndex != nil
    }

    private func startFeeding() {
        pendingFeeding = false
        guard feedingSheet != nil else { showFeedback("暂时无法喂食，请稍后重试"); return }
        pet.bounceUntil = .distantPast
        pet.feedingIndex = 0
        animationTick = 0
        refreshFeedingControls()
    }

    private func applyCareUpdate(_ update: PetRelationship.Update) {
        refreshRelationshipMenu(update.snapshot)
        showRelationshipFeedback(update)
        if update.didAdvanceStage && update.snapshot.stage == .familiar { nextNuzzleAt = Date() }
        if update.didAdvanceStage && update.snapshot.stage == .trusted && relationship.invitationsEnabled {
            invitationDue = elapsed()
        }
    }

    @objc private func toggleFeedingPrompts() {
        relationship.feedingPromptsEnabled.toggle()
        refreshFeedingControls()
    }

    private func refreshFeedingControls() {
        let canFeed = relationship.snapshot().canFeed
        let title = pendingFeeding ? "准备开饭…" : pet.feedingIndex != nil ? "正在吃饭…" : canFeed ? "喂食" : "已经吃饱了"
        let enabled = !playInProgress && panel.isVisible && !sleeping && !pendingFeeding && pet.feedingIndex == nil && !pendingPetting && invitation?.responded != true && canFeed
        feedingButton.title = title
        feedingButton.isEnabled = enabled
        feedingItem?.title = title
        feedingItem?.isEnabled = enabled
        promptItem?.state = relationship.feedingPromptsEnabled ? .on : .off
        let playTitle = pendingPlay ? "取消准备玩耍" : play != nil ? "结束玩耍" : "玩一会儿"
        let canPlay = panel.isVisible && !sleeping && (playInProgress ||
            (!pendingFeeding && pet.feedingIndex == nil && !pendingPetting && pet.reactionIndex == nil && invitation?.responded != true))
        playButton.title = playTitle
        playButton.isEnabled = canPlay
        playItem?.title = playTitle
        playItem?.isEnabled = canPlay
        if !canPlay && panel.isVisible && !sleeping {
            let reason = pendingFeeding || pet.feedingIndex != nil ? "正在吃饭" : "正在亲近"
            playButton.title = reason
            playItem?.title = "玩一会儿（\(reason)，请稍候）"
        }
        playButton.toolTip = "拖动或用方向键移动玩具，靠近猫爪停住；Esc 结束"
        playHelpItem?.isEnabled = panel.isVisible && !sleeping
        pet.acceptsInvitationResponse = !playInProgress && panel.isVisible && !sleeping && !pendingFeeding && invitation?.acceptsResponse == true
        invitationItem?.isEnabled = pet.acceptsInvitationResponse
        invitationPromptItem?.state = relationship.invitationsEnabled ? .on : .off
        let hoverArea = panel.frame.union(feedingPanel.frame)
        let show = panel.isVisible && !sleeping && (playInProgress || elapsedSeconds() < guideUntil || hoverArea.contains(NSEvent.mouseLocation))
        if show && !feedingPanel.isVisible { feedingPanel.orderFrontRegardless() }
        if !show && feedingPanel.isVisible { feedingPanel.orderOut(nil) }
    }

    @objc private func willSleep() {
        clearPlay()
        sleeping = true
        restartInvitationWait()
        pet.cancelGesture()
        pendingFeeding = false
        pendingPetting = false
        dismissControls()
    }

    @objc private func didWake() {
        sleeping = false
        restartInvitationWait()
        visibleSince = elapsedSeconds()
        refreshFeedingControls()
    }

    @objc private func screenChanged() {
        endPlay()
        lastInvitationTick = elapsed()
        placeAtScreenEdge()
        refreshFeedingControls()
    }

    private func dismissControls() {
        feedbackGeneration += 1
        feedbackPanel.orderOut(nil)
        feedingPanel.orderOut(nil)
        guideUntil = 0
    }

    private func tick() {
        guard panel.isVisible, !sleeping else { return }
        refreshFeedingControls()
        let now = elapsed()
        let passed = max(0, now - lastInvitationTick)
        lastInvitationTick = now
        if play != nil { advancePlay(passed); return }
        if invitation != nil {
            invitation?.advance(passed)
            pet.invitationIndex = invitation?.frame
            if invitation?.phase == .finished {
                invitation = nil
                pet.invitationIndex = nil
                finishAction()
                refreshFeedingControls()
            }
        }
        let duration = pet.feedingIndex != nil || pet.expectingIndex != nil ? 4 : pet.reactionIndex.map { pettedTicks[$0] }
            ?? pet.nuzzleIndex.map { nuzzleTicks[$0] }
            ?? pet.lickIndex.map { lickTicks[$0] }
            ?? (idlePlaying ? idleTicks[pet.frameIndex] : 4)
        animationTick += 1
        guard animationTick >= duration else { pet.checkLongPress(); return }
        animationTick = 0
        if let index = pet.expectingIndex {
            if index < expectingFrames.count - 1 { pet.expectingIndex = index + 1 }
            else { pet.expectingIndex = nil; finishAction() }
        } else if let index = pet.feedingIndex {
            if index == 22, let update = relationship.completeFeeding() {
                applyCareUpdate(update)
                if !update.didGrow { showFeedback("真好吃，吃饱啦！") }
            }
            if index < 29 {
                pet.feedingIndex = index + 1
            } else {
                pet.feedingIndex = nil
                finishAction()
            }
        } else if let index = pet.nuzzleIndex {
            if index < nuzzleTicks.count - 1 { pet.nuzzleIndex = index + 1 }
            else { pet.nuzzleIndex = nil; finishAction() }
        } else if let index = pet.reactionIndex {
            if index < pettedTicks.count - 1 { pet.reactionIndex = index + 1 }
            else { pet.reactionIndex = nil; finishAction() }
        } else if let index = pet.lickIndex {
            if index < lickTicks.count - 1 { pet.lickIndex = index + 1 }
            else { pet.lickIndex = nil; finishAction() }
        } else if idlePlaying {
            if pet.frameIndex < frameCount - 1 { pet.frameIndex += 1 }
            else { idlePlaying = false; finishAction() }
        }
        if !hasActiveAction {
            if pendingFeeding { startFeeding() }
            else if pendingPetting { startPetting() }
            else if pendingPlay { startPlay() }
            else if !invitationUnavailable && relationship.canInviteToday && now >= invitationDue && now >= feedbackUntil {
                startInvitation()
            }
            else if Date() >= nextNuzzleAt && relationship.snapshot().stage != .initial { startNuzzle() }
            else if feedingSheet != nil && relationship.recordFeedingPrompt(visibleFor: elapsedSeconds() - visibleSince) {
                pet.expectingIndex = 0
                showFeedback("想吃点东西啦", for: 5)
            } else if Date() >= nextIdleAt {
                if nextActionIsLick { pet.lickIndex = 0 }
                else { idlePlaying = true }
                nextActionIsLick.toggle()
            }
        }
        pet.checkLongPress()
    }

    private func finishAction() {
        pet.frameIndex = 0
        nextIdleAt = nextIdleTime(after: Date())
    }

    private func placeAtScreenEdge() {
        guard let screen = NSScreen.main else { return }
        let bounds = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: bounds.maxX - panel.frame.width - 20, y: bounds.minY + 20))
        feedingPanel.setFrameOrigin(NSPoint(x: max(bounds.minX, min(bounds.maxX - feedingPanel.frame.width, panel.frame.midX - feedingPanel.frame.width / 2)), y: panel.frame.maxY + 2))
        feedbackPanel.setFrameOrigin(NSPoint(
            x: max(bounds.minX, min(bounds.maxX - feedbackPanel.frame.width, panel.frame.midX - feedbackPanel.frame.width / 2)),
            y: min(bounds.maxY - feedbackPanel.frame.height, feedingPanel.frame.maxY + 2)))
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshFeedingControls()
        refreshRelationshipMenu(relationship.snapshot())
    }

    private func refreshRelationshipMenu(_ snapshot: PetRelationship.Snapshot) {
        relationshipItem.title = "相伴 \(snapshot.daysTogether) 天 · \(title(for: snapshot.stage))"
        todayItem.title = snapshot.didGrowToday ? "今天：已经照料" : "今天：还没照料"
    }

    private func title(for stage: PetRelationship.Stage) -> String {
        switch stage {
        case .initial: "初识"
        case .familiar: "熟悉"
        case .trusted: "信任"
        }
    }

    private func showRelationshipFeedback(_ update: PetRelationship.Update) {
        guard update.didGrow else { return }
        let stage = title(for: update.snapshot.stage)
        let visualText = update.didAdvanceStage ? "\(stage)啦！" : "♥ +1"
        let announcement = update.didAdvanceStage
            ? "你们的关系已变为\(stage)。"
            : "亲密天数增加一天。"

        showFeedback(visualText, announcement: announcement)
    }

    private func showFeedback(_ text: String, for seconds: TimeInterval = 1.8, announcement: String? = nil) {
        guard panel.isVisible, !sleeping else { return }
        feedbackGeneration += 1
        feedbackUntil = elapsed() + seconds
        let generation = feedbackGeneration
        feedbackLabel.stringValue = text
        feedbackPanel.orderFrontRegardless()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: announcement ?? text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.feedbackGeneration == generation else { return }
            self.feedbackPanel.orderOut(nil)
        }
    }

    @objc private func toggleVisibility() {
        restartInvitationWait()
        if panel.isVisible {
            clearPlay()
            dismissControls()
            pendingFeeding = false
            pendingPetting = false
            pet.cancelGesture()
            panel.orderOut(nil)
            visibilityItem.title = "显示猫咪"
        } else {
            nextNuzzleAt = Date().addingTimeInterval(180)
            visibleSince = elapsedSeconds()
            placeAtScreenEdge()
            panel.orderFrontRegardless()
            visibilityItem.title = "隐藏猫咪"
        }
        refreshFeedingControls()
    }

    @objc private func quit() { clearPlay(); NSApp.terminate(nil) }
}

private extension PetRelationship {
    static func runChecks() {
        let suiteName = "dev.pixelpals.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!
        let relationship = PetRelationship(defaults: defaults, calendar: calendar, now: { now })

        let initial = relationship.snapshot()
        precondition(initial.daysTogether == 1)
        precondition(initial.intimacyDays == 0)
        precondition(initial.stage == .initial)
        precondition(!initial.didGrowToday)

        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!
        precondition(
            PetRelationship(defaults: defaults, calendar: calendar, now: { now }).snapshot()
                .daysTogether
                == 2)
        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!

        let first = relationship.recordPetting()
        precondition(first.didGrow)
        precondition(!first.didAdvanceStage)
        precondition(first.snapshot.intimacyDays == 1)
        precondition(first.snapshot.didGrowToday)

        now = now.addingTimeInterval(60)
        let repeated = relationship.recordPetting()
        precondition(!repeated.didGrow)
        precondition(!repeated.didAdvanceStage)
        precondition(repeated.snapshot.intimacyDays == 1)

        let restored = PetRelationship(defaults: defaults, calendar: calendar, now: { now })
        let restoredSnapshot = restored.snapshot()
        precondition(restoredSnapshot.intimacyDays == 1)
        precondition(restoredSnapshot.daysTogether == 1)
        precondition(restoredSnapshot.stage == .initial)
        precondition(restoredSnapshot.didGrowToday)

        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!
        precondition(restored.snapshot().daysTogether == 2)
        let nextDay = restored.recordPetting()
        precondition(nextDay.didGrow)
        precondition(!nextDay.didAdvanceStage)
        precondition(nextDay.snapshot.intimacyDays == 2)
        precondition(nextDay.snapshot.daysTogether == 2)

        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 11, hour: 12))!
        let afterAbsence = restored.recordPetting()
        precondition(afterAbsence.snapshot.intimacyDays == 3)
        precondition(afterAbsence.snapshot.daysTogether == 5)
        precondition(afterAbsence.snapshot.stage == .familiar)
        precondition(afterAbsence.didAdvanceStage)

        for day in 12...14 {
            now = calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: 12))!
            let update = restored.recordPetting()
            precondition(update.didGrow && !update.didAdvanceStage)
        }
        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: 12))!
        let trusted = restored.recordPetting()
        precondition(trusted.snapshot.intimacyDays == 7)
        precondition(trusted.snapshot.stage == .trusted)
        precondition(trusted.didAdvanceStage)

        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 12))!
        let rolledBack = restored.recordPetting()
        precondition(!rolledBack.didGrow)
        precondition(rolledBack.snapshot.intimacyDays == 7)
        precondition(rolledBack.snapshot.daysTogether >= 1)
        now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 16, hour: 12))!
        precondition(restored.recordPetting().snapshot.intimacyDays == 8)

        // ponytail: malformed persistence is unreachable through Snapshot/Update; direct fixture setup avoids a production test hook.
        let undecodable = Data([0x00, 0x01, 0x02])
        defaults.set(undecodable, forKey: PetRelationship.stateKey)
        now = calendar.date(from: DateComponents(year: 2026, month: 4, day: 1, hour: 12))!
        let recovered = PetRelationship(defaults: defaults, calendar: calendar, now: { now })
        precondition(recovered.snapshot().intimacyDays == 0)
        precondition(
            defaults.dictionaryRepresentation().values.contains { ($0 as? Data) == undecodable })
        precondition(recovered.recordPetting().snapshot.intimacyDays == 1)
        precondition(
            PetRelationship(defaults: defaults, calendar: calendar, now: { now }).snapshot()
                .intimacyDays
                == 1)

        let invalid = PetRelationship.State(
            version: 1,
            adoptedAt: now,
            intimacyDays: -1,
            lastGrowthAt: nil
        )
        let invalidData = try! PropertyListEncoder().encode(invalid)
        defaults.set(invalidData, forKey: PetRelationship.stateKey)
        let recoveredInvalid = PetRelationship(defaults: defaults, calendar: calendar, now: { now })
        precondition(recoveredInvalid.snapshot().intimacyDays == 0)
        precondition(
            defaults.dictionaryRepresentation().values.contains { ($0 as? Data) == invalidData })
        precondition(recoveredInvalid.recordPetting().snapshot.intimacyDays == 1)
        precondition(
            PetRelationship(defaults: defaults, calendar: calendar, now: { now }).snapshot()
                .intimacyDays
                == 1)

        let unsupported = PetRelationship.State(
            version: 2,
            adoptedAt: now,
            intimacyDays: 0,
            lastGrowthAt: nil
        )
        defaults.set(
            try! PropertyListEncoder().encode(unsupported), forKey: PetRelationship.stateKey)
        precondition(
            PetRelationship(defaults: defaults, calendar: calendar, now: { now }).snapshot()
                .intimacyDays
                == 0)
        defaults.set("not relationship data", forKey: PetRelationship.stateKey)
        precondition(
            PetRelationship(defaults: defaults, calendar: calendar, now: { now }).snapshot()
                .intimacyDays
                == 0)
        precondition(
            defaults.dictionaryRepresentation().values.contains {
                ($0 as? String) == "not relationship data"
            })

        let maxed = PetRelationship.State(
            version: 1,
            adoptedAt: now.addingTimeInterval(-86_400),
            intimacyDays: Int.max,
            lastGrowthAt: now.addingTimeInterval(-86_400)
        )
        defaults.set(try! PropertyListEncoder().encode(maxed), forKey: PetRelationship.stateKey)
        let saturated = PetRelationship(defaults: defaults, calendar: calendar, now: { now })
        let saturatedUpdate = saturated.recordPetting()
        precondition(!saturatedUpdate.didGrow)
        precondition(saturatedUpdate.snapshot.intimacyDays == Int.max)

        let zoneSuiteName = "dev.pixelpals.time-zone-check.\(UUID().uuidString)"
        let zoneDefaults = UserDefaults(suiteName: zoneSuiteName)!
        zoneDefaults.removePersistentDomain(forName: zoneSuiteName)
        defer { zoneDefaults.removePersistentDomain(forName: zoneSuiteName) }
        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var zoneNow = losAngeles.date(
            from: DateComponents(year: 2026, month: 1, day: 1, hour: 23, minute: 30))!
        let westCoastRelationship = PetRelationship(
            defaults: zoneDefaults,
            calendar: losAngeles,
            now: { zoneNow }
        )
        precondition(westCoastRelationship.recordPetting().snapshot.intimacyDays == 1)
        var honolulu = Calendar(identifier: .gregorian)
        honolulu.timeZone = TimeZone(identifier: "Pacific/Honolulu")!
        let islandRelationship = PetRelationship(
            defaults: zoneDefaults, calendar: honolulu, now: { zoneNow })
        precondition(!islandRelationship.recordPetting().didGrow)
        zoneNow = honolulu.date(
            from: DateComponents(year: 2026, month: 1, day: 2, hour: 0, minute: 30))!
        precondition(islandRelationship.recordPetting().snapshot.intimacyDays == 2)
    }
}

@main
private enum PixelPals {
static func main() {
if CommandLine.arguments.contains("--check") {
    precondition(sheet.size == NSSize(width: 1536, height: 2304))
    precondition(idleX.count == 7 && idleX.last == sheet.size.width && idleY.count == 10 && idleY.last == sheet.size.height && frameCount == 52)
    precondition(pettedSheet.size == NSSize(width: 1536, height: 1280))
    precondition(pettedX.last == pettedSheet.size.width && pettedY.last == pettedSheet.size.height)
    precondition(lickSheet.size == NSSize(width: 1536, height: 1280) && lickX.last == lickSheet.size.width && lickY.last == lickSheet.size.height)
    precondition(feedingBitmap?.pixelsHigh == 1280 && feedingSheet?.size == NSSize(width: 1536, height: 1280))
    precondition(pettedTicks.count == 29 && lickTicks.count == 26 && nuzzleTicks.count == 18)
    precondition(!isPetGesture(0.1, 20) && isPetGesture(0.3, 20) && isPetGesture(0.6, 0))
    let wait = nextIdleTime(after: .distantPast).timeIntervalSince(.distantPast)
    precondition((10...15).contains(wait))
    let view = PetView(frame: NSRect(x: 0, y: 0, width: 180, height: 144))
    precondition(!view.isOnCat(NSPoint(x: 2, y: 2)) && view.isOnCat(NSPoint(x: 72, y: 70)))
    InvitationAction.runChecks()
    PetRelationship.runChecks()
    print("Pet frames, gestures, and relationship OK")
} else {
    let app = NSApplication.shared
    let delegate = PetApp()
    app.delegate = delegate
    app.run()
}

}
}
