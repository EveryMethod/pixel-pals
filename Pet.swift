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
private let idleY: [CGFloat] = [0, 256, 512, 768, 1024]
private let lickX: [CGFloat] = [0, 256, 512, 768, 1024, 1280, 1536]
private let lickY: [CGFloat] = [0, 256, 512, 768, 1024, 1280]
private let pettedX: [CGFloat] = [0, 256, 512, 768, 1024, 1280, 1536]
private let pettedY: [CGFloat] = [0, 256, 512, 768, 1024, 1280]
private let lickTicks = Array(repeating: 4, count: 26)
private let pettedTicks = [3, 3, 3, 3, 3, 1, 1, 1, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 1, 1, 1, 3, 3, 3, 3, 3, 3]
private let nuzzleTicks = [3, 1, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 3, 1, 4, 4, 4]
// A missing feeding resource disables only feeding, not the existing pet.
private let feedingBitmap: NSBitmapImageRep? = {
    guard let url = Bundle.main.url(forResource: "feeding", withExtension: "png"),
          let data = try? Data(contentsOf: url), let bitmap = NSBitmapImageRep(data: data),
          bitmap.pixelsWide == 1536, bitmap.pixelsHigh == 1024,
          bitmap.hasAlpha, (bitmap.colorAt(x: 0, y: 0)?.alphaComponent ?? 1) < 0.1 else { return nil }
    return bitmap
}()
private let feedingSheet: NSImage? = {
    guard feedingBitmap != nil,
          let url = Bundle.main.url(forResource: "feeding", withExtension: "png") else { return nil }
    let image = NSImage(contentsOf: url)
    image?.size = NSSize(width: 1536, height: 1024)
    return image
}()
private let expectingFrames = [0, 1, 2, 3, 2, 1, 0]
private let frameCount = 24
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

        enum CodingKeys: String, CodingKey {
            case version, adoptedAt, intimacyDays, lastGrowthAt, lastFedAt, lastPromptAt
            case showedFeedingGuide, feedingPromptsEnabled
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
    var frameIndex = 0 { didSet { needsDisplay = true } }
    var reactionIndex: Int? { didSet { needsDisplay = true } }
    var nuzzleIndex: Int? { didSet { needsDisplay = true } }
    var lickIndex: Int? { didSet { needsDisplay = true } }
    var feedingIndex: Int? { didSet { needsDisplay = true } }
    var expectingIndex: Int? { didSet { needsDisplay = true } }
    var bounceUntil = Date.distantPast
    private var pressStarted: Date?
    private var previousPoint = NSPoint.zero
    private var distance: CGFloat = 0

    private var sprite: (image: NSImage, bitmap: NSBitmapImageRep, index: Int, columns: Int) {
        if let index = expectingIndex, let image = feedingSheet, let bitmap = feedingBitmap {
            return (image, bitmap, expectingFrames[index], 6)
        }
        if let index = feedingIndex, let image = feedingSheet, let bitmap = feedingBitmap {
            return (image, bitmap, index, 6)
        }
        if let index = reactionIndex { return (pettedSheet, pettedBitmap, index, 6) }
        if let index = nuzzleIndex { return (nuzzleSheet, nuzzleBitmap, index, 6) }
        if let index = lickIndex { return (lickSheet, lickBitmap, index, 6) }
        return (sheet, idleBitmap, frameIndex, 6)
    }

    override func draw(_ dirtyRect: NSRect) {
        let current = sprite
        let source = NSRect(x: current.index % current.columns * 256,
                            y: Int(current.image.size.height) - (current.index / current.columns + 1) * 256,
                            width: 256, height: 256)
        NSGraphicsContext.current?.imageInterpolation = .high
        current.image.draw(in: bounds.offsetBy(dx: 0, dy: Date() < bounceUntil ? 6 : 0),
                           from: source, operation: .sourceOver, fraction: 1)
    }

    func isOnCat(_ point: NSPoint) -> Bool {
        let point = NSPoint(x: point.x, y: point.y - (Date() < bounceUntil ? 6 : 0))
        guard bounds.contains(point) else { return false }
        let current = sprite
        let x = current.index % current.columns * 256 + min(255, Int(point.x / bounds.width * 256))
        let y = current.index / current.columns * 256 + min(255, Int((1 - point.y / bounds.height) * 256))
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
    override func accessibilityLabel() -> String? { "Pet, press or stroke to pet" }
    override func accessibilityPerformPress() -> Bool { onPet?(); return true }
}

private final class PetApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 144, height: 144),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    private let feedbackPanel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 220, height: 44),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    private let feedbackLabel = NSTextField(labelWithString: "")
    private let pet = PetView(frame: NSRect(x: 0, y: 0, width: 144, height: 144))
    private let relationship: PetRelationship
    private let feedingPanel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 144, height: 32),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    private let feedingButton = NSButton(title: "Feed", target: nil, action: nil)
    private var feedingItem: NSMenuItem!
    private var promptItem: NSMenuItem!
    private var pendingFeeding = false
    private var visibleSince = elapsedSeconds()
    private var guideUntil: TimeInterval = 0
    private var sleeping = false

    init(relationship: PetRelationship = PetRelationship()) {
        self.relationship = relationship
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
        feedingButton.frame = feedingPanel.contentView!.bounds
        feedingButton.bezelStyle = .rounded
        feedingButton.target = self
        feedingButton.action = #selector(requestFeeding)
        feedingButton.setAccessibilityLabel("Feed cat")
        feedingPanel.title = "Feed cat"
        feedingPanel.contentView!.addSubview(feedingButton)
        pet.onClick = { [weak self] in
            guard let self else { return }
            guard !self.pendingFeeding && self.pet.feedingIndex == nil else {
                self.showFeedback("Enjoying a meal")
                return
            }
            self.pet.bounceUntil = Date().addingTimeInterval(0.7)
            self.pet.needsDisplay = true
        }
        pet.onPet = { [weak self] in
            guard let self else { return }
            guard !self.pendingFeeding && self.pet.feedingIndex == nil && !self.pendingPetting else {
                self.showFeedback("One moment…")
                return
            }
            self.pet.bounceUntil = .distantPast
            if self.pet.reactionIndex == nil {
                if self.pet.expectingIndex != nil || self.pet.lickIndex != nil || self.pet.nuzzleIndex != nil || (self.idlePlaying && self.pet.frameIndex > 0) {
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
        feedingItem = NSMenuItem(title: "Feed", action: #selector(requestFeeding), keyEquivalent: "")
        feedingItem.target = self
        menu.addItem(feedingItem)
        promptItem = NSMenuItem(title: "Offer feeding reminders", action: #selector(toggleFeedingPrompts), keyEquivalent: "")
        promptItem.target = self
        menu.addItem(promptItem)
        menu.addItem(.separator())
        visibilityItem = NSMenuItem(title: "Hide Pet", action: #selector(toggleVisibility), keyEquivalent: "")
        visibilityItem.target = self
        menu.addItem(visibilityItem)
        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        menu.delegate = self
        statusItem.menu = menu
        refreshRelationshipMenu(relationship.snapshot())
        if relationship.consumeFeedingGuide() {
            guideUntil = elapsedSeconds() + 8
            showFeedback("Feed, or hold / stroke to pet", for: 8)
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
        guard !pendingFeeding, pet.feedingIndex == nil, !pendingPetting else {
            showFeedback("One moment…")
            return
        }
        guard feedingSheet != nil else {
            showFeedback("Meal unavailable. Please try again.", for: 3)
            return
        }
        guard relationship.snapshot().canFeed else { showFeedback("Already full"); return }
        pet.cancelGesture()
        pendingFeeding = true
        guideUntil = 0
        refreshFeedingControls()
        if !hasActiveAction { startFeeding() }
    }

    private var hasActiveAction: Bool {
        idlePlaying || pet.reactionIndex != nil || pet.lickIndex != nil || pet.nuzzleIndex != nil || pet.feedingIndex != nil || pet.expectingIndex != nil
    }

    private func startFeeding() {
        pendingFeeding = false
        guard feedingSheet != nil else { showFeedback("Meal unavailable. Please try again."); return }
        pet.bounceUntil = .distantPast
        pet.feedingIndex = 0
        animationTick = 0
        refreshFeedingControls()
    }

    private func applyCareUpdate(_ update: PetRelationship.Update) {
        refreshRelationshipMenu(update.snapshot)
        showRelationshipFeedback(update)
        if update.didAdvanceStage && update.snapshot.stage == .familiar { nextNuzzleAt = Date() }
    }

    @objc private func toggleFeedingPrompts() {
        relationship.feedingPromptsEnabled.toggle()
        refreshFeedingControls()
    }

    private func refreshFeedingControls() {
        let canFeed = relationship.snapshot().canFeed
        let title = pendingFeeding ? "Preparing…" : pet.feedingIndex != nil ? "Enjoying a meal…" : canFeed ? "Feed" : "Already full"
        let enabled = panel.isVisible && !sleeping && !pendingFeeding && pet.feedingIndex == nil && !pendingPetting && canFeed
        feedingButton.title = title
        feedingButton.isEnabled = enabled
        feedingItem?.title = title
        feedingItem?.isEnabled = enabled
        promptItem?.state = relationship.feedingPromptsEnabled ? .on : .off
        let hoverArea = panel.frame.union(feedingPanel.frame)
        let show = panel.isVisible && !sleeping && (elapsedSeconds() < guideUntil || hoverArea.contains(NSEvent.mouseLocation))
        if show && !feedingPanel.isVisible { feedingPanel.orderFrontRegardless() }
        if !show && feedingPanel.isVisible { feedingPanel.orderOut(nil) }
    }

    @objc private func willSleep() {
        sleeping = true
        pet.cancelGesture()
        pendingFeeding = false
        pendingPetting = false
        dismissControls()
    }

    @objc private func didWake() {
        sleeping = false
        visibleSince = elapsedSeconds()
        refreshFeedingControls()
    }

    @objc private func screenChanged() { placeAtScreenEdge() }

    private func dismissControls() {
        feedbackGeneration += 1
        feedbackPanel.orderOut(nil)
        feedingPanel.orderOut(nil)
        guideUntil = 0
    }

    private func tick() {
        guard panel.isVisible, !sleeping else { return }
        refreshFeedingControls()
        let duration = pet.feedingIndex != nil || pet.expectingIndex != nil ? 5 : pet.reactionIndex.map { pettedTicks[$0] }
            ?? pet.nuzzleIndex.map { nuzzleTicks[$0] }
            ?? pet.lickIndex.map { lickTicks[$0] }
            ?? 4
        animationTick += 1
        guard animationTick >= duration else { pet.checkLongPress(); return }
        animationTick = 0
        if let index = pet.expectingIndex {
            if index < expectingFrames.count - 1 { pet.expectingIndex = index + 1 }
            else { pet.expectingIndex = nil; finishAction() }
        } else if let index = pet.feedingIndex {
            if index == 19, let update = relationship.completeFeeding() {
                applyCareUpdate(update)
                if !update.didGrow { showFeedback("That was lovely. All full!") }
            }
            if index < 23 {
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
            else if Date() >= nextNuzzleAt && relationship.snapshot().stage != .initial { startNuzzle() }
            else if feedingSheet != nil && relationship.recordFeedingPrompt(visibleFor: elapsedSeconds() - visibleSince) {
                pet.expectingIndex = 0
                showFeedback("A little snack?", for: 5)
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
        feedingPanel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: panel.frame.maxY + 2))
        feedbackPanel.setFrameOrigin(NSPoint(
            x: max(bounds.minX, min(bounds.maxX - feedbackPanel.frame.width, panel.frame.midX - feedbackPanel.frame.width / 2)),
            y: min(bounds.maxY - feedbackPanel.frame.height, feedingPanel.frame.maxY + 2)))
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshFeedingControls()
        refreshRelationshipMenu(relationship.snapshot())
    }

    private func refreshRelationshipMenu(_ snapshot: PetRelationship.Snapshot) {
        let day = snapshot.daysTogether == 1 ? "day" : "days"
        relationshipItem.title = "Together \(snapshot.daysTogether) \(day) · \(title(for: snapshot.stage))"
        todayItem.title = snapshot.didGrowToday ? "Today: Cared for" : "Today: Ready for care"
    }

    private func title(for stage: PetRelationship.Stage) -> String {
        switch stage {
        case .initial: "Initial"
        case .familiar: "Familiar"
        case .trusted: "Trusted"
        }
    }

    private func showRelationshipFeedback(_ update: PetRelationship.Update) {
        guard update.didGrow else { return }
        let stage = title(for: update.snapshot.stage)
        let visualText = update.didAdvanceStage ? "\(stage)!" : "♥ +1"
        let announcement = update.didAdvanceStage
            ? "Relationship is now \(stage)."
            : "Relationship grew by one."

        showFeedback(visualText, announcement: announcement)
    }

    private func showFeedback(_ text: String, for seconds: TimeInterval = 1.8, announcement: String? = nil) {
        guard panel.isVisible, !sleeping else { return }
        feedbackGeneration += 1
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
        if panel.isVisible {
            dismissControls()
            pendingFeeding = false
            pendingPetting = false
            pet.cancelGesture()
            panel.orderOut(nil)
            visibilityItem.title = "Show Pet"
        } else {
            nextNuzzleAt = Date().addingTimeInterval(180)
            visibleSince = elapsedSeconds()
            placeAtScreenEdge()
            panel.orderFrontRegardless()
            visibilityItem.title = "Hide Pet"
        }
        refreshFeedingControls()
    }

    @objc private func quit() { NSApp.terminate(nil) }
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

if CommandLine.arguments.contains("--check") {
    precondition(sheet.size == NSSize(width: 1536, height: 1024))
    precondition(idleX.count == 7 && idleX.last == sheet.size.width && idleY.count == 5 && idleY.last == sheet.size.height && frameCount == 24)
    precondition(pettedSheet.size == NSSize(width: 1536, height: 1280))
    precondition(pettedX.last == pettedSheet.size.width && pettedY.last == pettedSheet.size.height)
    precondition(lickSheet.size == NSSize(width: 1536, height: 1280) && lickX.last == lickSheet.size.width && lickY.last == lickSheet.size.height)
    precondition(!isPetGesture(0.1, 20) && isPetGesture(0.3, 20) && isPetGesture(0.6, 0))
    let wait = nextIdleTime(after: .distantPast).timeIntervalSince(.distantPast)
    precondition((10...15).contains(wait))
    let view = PetView(frame: NSRect(x: 0, y: 0, width: 144, height: 144))
    precondition(!view.isOnCat(NSPoint(x: 2, y: 2)) && view.isOnCat(NSPoint(x: 72, y: 70)))
    PetRelationship.runChecks()
    print("Pet frames, gestures, and relationship OK")
} else {
    let app = NSApplication.shared
    let delegate = PetApp()
    app.delegate = delegate
    app.run()
}
