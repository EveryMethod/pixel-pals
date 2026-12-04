import AppKit
import PixelPalsCore

final class PetBubbleButton: NSButton {
    var icon: BubbleIcon? {
        didSet {
            if icon != oldValue { needsDisplay = true }
        }
    }
    private var hovering = false
    private var hoverTracking: NSTrackingArea?

    init(title: String, icon: BubbleIcon) {
        self.icon = icon
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        setButtonType(.momentaryChange)
        font = .systemFont(ofSize: 12, weight: .medium)
        focusRingType = .exterior
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var fittingWidth: CGFloat {
        ceil((title as NSString).size(withAttributes: [.font: font!]).width) + (icon == nil ? 24 : 46)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let tracking = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(tracking)
        hoverTracking = tracking
        hovering = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        needsDisplay = true
    }

    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 1, dy: 1) }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 15, yRadius: 15).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isEnabled && (hovering || isHighlighted) {
            (dark ? NSColor.white : NSColor.black).withAlphaComponent(isHighlighted ? 0.16 : 0.07).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 15, yRadius: 15).fill()
        }
        let textColor = isEnabled ? NSColor.labelColor : NSColor.secondaryLabelColor
        let attributes: [NSAttributedString.Key: Any] = [.font: font!, .foregroundColor: textColor]
        let textSize = (title as NSString).size(withAttributes: attributes)
        let contentWidth = textSize.width + (icon == nil ? 0 : 22)
        let startX = (bounds.width - contentWidth) / 2
        (title as NSString).draw(
            at: NSPoint(x: startX + (icon == nil ? 0 : 22), y: (bounds.height - textSize.height) / 2),
            withAttributes: attributes
        )
        guard let icon else { return }
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: startX, yBy: (bounds.height - 16) / 2)
        transform.concat()
        let color = icon == .bowl && isEnabled
            ? (dark ? NSColor(calibratedRed: 0.80, green: 0.71, blue: 0.51, alpha: 1)
                    : NSColor(calibratedRed: 0.54, green: 0.44, blue: 0.28, alpha: 1))
            : textColor
        color.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1.3
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        switch icon {
        case .bowl:
            path.appendOval(in: NSRect(x: 1, y: 9, width: 14, height: 4))
            path.move(to: NSPoint(x: 1, y: 11))
            path.curve(to: NSPoint(x: 5, y: 3), controlPoint1: NSPoint(x: 2, y: 5), controlPoint2: NSPoint(x: 3, y: 3))
            path.line(to: NSPoint(x: 11, y: 3))
            path.curve(to: NSPoint(x: 15, y: 11), controlPoint1: NSPoint(x: 13, y: 3), controlPoint2: NSPoint(x: 14, y: 5))
        case .feather:
            path.move(to: NSPoint(x: 3, y: 4))
            path.curve(to: NSPoint(x: 14, y: 15), controlPoint1: NSPoint(x: 2, y: 10), controlPoint2: NSPoint(x: 9, y: 15))
            path.curve(to: NSPoint(x: 3, y: 4), controlPoint1: NSPoint(x: 14, y: 9), controlPoint2: NSPoint(x: 10, y: 3))
            path.move(to: NSPoint(x: 1, y: 1))
            path.line(to: NSPoint(x: 11, y: 12))
            path.move(to: NSPoint(x: 7, y: 7))
            path.line(to: NSPoint(x: 11, y: 7))
        }
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class PetBubbleView: NSVisualEffectView {
    let feedingButton = PetBubbleButton(title: "喂食", icon: .bowl)
    let playButton = PetBubbleButton(title: "玩一会儿", icon: .feather)
    var onHoverChanged: ((Bool) -> Void)?

    private let surface = NSView()
    private let divider = NSView()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private var hoverTracking: NSTrackingArea?
    private var lastAppliedState: BubbleState?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 194, height: 40))
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 20
        layer?.masksToBounds = true
        surface.frame = bounds
        surface.autoresizingMask = [.width, .height]
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 20
        surface.layer?.borderWidth = 1
        divider.wantsLayer = true
        addSubview(surface)
        addSubview(divider)
        messageLabel.font = .systemFont(ofSize: 12, weight: .medium)
        messageLabel.textColor = .labelColor
        messageLabel.alignment = .center
        messageLabel.maximumNumberOfLines = 0
        addSubview(messageLabel)
        addSubview(feedingButton)
        addSubview(playButton)
        updateSurface()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func accessibilityChanged() {
        updateSurface()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSurface()
        feedingButton.needsDisplay = true
        playButton.needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let tracking = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(tracking)
        hoverTracking = tracking
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    func apply(_ state: BubbleState) {
        guard state != lastAppliedState else { return }
        lastAppliedState = state

        if feedingButton.title != state.feedingButtonTitle { feedingButton.title = state.feedingButtonTitle }
        feedingButton.icon = state.feedingButtonIcon
        feedingButton.isEnabled = state.feedingButtonEnabled
        feedingButton.setAccessibilityLabel(state.feedingButtonAccessibilityLabel)
        feedingButton.toolTip = state.feedingButtonToolTip

        if playButton.title != state.playButtonTitle { playButton.title = state.playButtonTitle }
        playButton.isEnabled = state.playButtonEnabled
        playButton.toolTip = state.playButtonToolTip

        let showsActions = state.showsActions
        let message = state.message
        feedingButton.isHidden = !showsActions
        playButton.isHidden = !showsActions
        messageLabel.isHidden = message == nil
        messageLabel.stringValue = message ?? ""

        let feedWidth = max(70, feedingButton.fittingWidth)
        let playWidth = max(96, playButton.fittingWidth)
        var width = showsActions ? feedWidth + playWidth + 18 : 156
        var messageHeight: CGFloat = 0
        if let message {
            let attributes: [NSAttributedString.Key: Any] = [.font: messageLabel.font!]
            width = max(width, min(252, ceil((message as NSString).size(withAttributes: attributes).width) + 32))
            messageHeight = ceil((message as NSString).boundingRect(
                with: NSSize(width: width - 32, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attributes
            ).height) + 2
        }
        let height = showsActions ? 40 + (message == nil ? 0 : messageHeight + 12) : max(40, messageHeight + 24)
        setFrameSize(NSSize(width: width, height: height))

        let extra = max(0, width - feedWidth - playWidth - 18) / 2
        feedingButton.frame = NSRect(x: 4, y: 4, width: feedWidth + extra, height: 32)
        let dividerX = feedingButton.frame.maxX + 5
        divider.frame = NSRect(x: dividerX, y: 12, width: 0.5, height: 16)
        divider.isHidden = !showsActions
        playButton.frame = NSRect(x: dividerX + 5, y: 4, width: playWidth + extra, height: 32)
        messageLabel.frame = NSRect(
            x: 16,
            y: showsActions ? 44 : (height - messageHeight) / 2,
            width: width - 32,
            height: messageHeight
        )
        needsDisplay = true
    }

    private func updateSurface() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let tint = dark
            ? NSColor(calibratedRed: 0.20, green: 0.22, blue: 0.25, alpha: solid ? 1 : 0.72)
            : NSColor(calibratedRed: 0.91, green: 0.92, blue: 0.92, alpha: solid ? 1 : 0.65)
        surface.layer?.backgroundColor = tint.cgColor
        surface.layer?.borderColor = (dark ? NSColor.white : NSColor.black)
            .withAlphaComponent(contrast ? 0.6 : dark ? 0.18 : 0.12).cgColor
        divider.layer?.backgroundColor = (dark ? NSColor.white : NSColor.black)
            .withAlphaComponent(contrast ? 0.6 : 0.20).cgColor
    }
}
