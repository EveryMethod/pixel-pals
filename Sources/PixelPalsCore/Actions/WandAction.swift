import Foundation
import CoreGraphics

public struct WandAction: Equatable {
    public enum Phase: Equatable {
        case playing
        case grabbing
        case satisfied
        case returning
        case finished
    }

    public let spec: WandSequenceSpec
    public private(set) var phase: Phase = .playing
    public private(set) var target = CGPoint(x: 145, y: 112)
    public private(set) var succeeded = false
    public private(set) var side = 1
    public private(set) var reach: Double = 0
    private var duration: Double = 0
    private var phaseTime: Double = 0
    private var dwell: Double = 0
    private var dwellOrigin = CGPoint(x: 145, y: 112)
    private var stillTime: TimeInterval = 0
    private var escapeWindow: TimeInterval = 0
    private var searchRemaining: TimeInterval = 0
    private var lastPreyPosition = CGPoint.zero
    private var moved = false
    private var returnPose = 0
    private var returnTarget = CGPoint.zero
    private var returnTime: Double = 0
    private var releaseExtension: Double = 0
    public private(set) var gaze: Double = 0

    public init(spec: WandSequenceSpec = SequenceManifest.builtInDefault.wand!) {
        self.spec = spec
    }

    public var area: CGRect { spec.area }
    public var dwellTime: TimeInterval { spec.dwellTime }
    public var isFinished: Bool { phase == .finished }
    public var acceptsMovement: Bool { phase == .playing }

    public var visualAction: SemanticPetAction {
        guard phase == .playing else { return .play }
        if searchRemaining > 0 { return .missedPounce }
        return moved && stillTime >= 0.25 ? .stalk : .play
    }

    public var wandVisualPhase: WandVisualPhase {
        switch phase {
        case .playing:
            if searchRemaining > 0 { return .none }
            if moved && stillTime >= 0.25 { return .crouching }
            if reach > 0.25 || (moved && target.y < 76) { return .probing }
            return .none
        case .grabbing:
            return .pouncing
        case .satisfied:
            return .satisfied
        case .returning:
            let grabBase = side < 0 ? spec.leftGrabBasePose : spec.rightGrabBasePose
            if releaseExtension > 0 || returnPose >= grabBase {
                return .releasing
            }
            return reach > 0.25 ? .probing : .none
        case .finished:
            return .none
        }
    }

    public var lookTarget: CGPoint {
        guard visualAction == .missedPounce else { return displayTarget }
        if searchRemaining > 0.36 {
            return lastPreyPosition
        }
        let u = min(1.0, max(0.0, (0.36 - searchRemaining) / 0.36))
        let h = u * u * (3.0 - 2.0 * u)
        return CGPoint(
            x: lastPreyPosition.x + (displayTarget.x - lastPreyPosition.x) * h,
            y: lastPreyPosition.y + (displayTarget.y - lastPreyPosition.y) * h
        )
    }

    public var canGrab: Bool {
        moved && (8...32).contains(target.y) &&
            ((30...72).contains(target.x) || (108...150).contains(target.x))
    }

    /// Extension of the catching paw. The toy waits for contact before it follows the paw.
    public var pawExtension: Double {
        switch phase {
        case .grabbing:
            let t = min(1, max(0, (phaseTime / spec.grabbingDuration - 0.16) / 0.30))
            return t * t * (3 - 2 * t)
        case .satisfied:
            return 1
        case .returning:
            return releaseExtension * toyOpacity
        default:
            return 0
        }
    }

    public var displayTarget: CGPoint {
        let held = CGPoint(x: side < 0 ? 64 : 100, y: side < 0 ? 46 : 36)
        switch phase {
        case .grabbing:
            // Keep the toy still while the paw reaches it; only then bring it back.
            let progress = min(1, max(0, (phaseTime / spec.grabbingDuration - 0.46) / 0.47))
            return CGPoint(
                x: target.x + (held.x - target.x) * progress,
                y: target.y + (held.y - target.y) * progress
            )
        case .satisfied:
            let swayX = sin(phaseTime * 9.0) * 1.5
            let swayY = abs(sin(phaseTime * 4.5)) * 0.9
            return CGPoint(x: held.x + swayX, y: held.y - swayY)
        case .returning:
            return returnTarget
        default:
            return target
        }
    }

    public var toyOpacity: Double {
        phase == .returning ? max(0, 1 - returnTime / 0.3) : 1
    }

    public var pose: Int? {
        let base = side < 0 ? spec.leftBasePose : spec.rightBasePose
        switch phase {
        case .playing:
            return reach > 0 ? base + min(5, Int(reach)) : nil
        case .grabbing:
            if side < 0 {
                return spec.leftGrabBasePose + min(5, Int(phaseTime / 0.14))
            }
            let step = min(7, Int(phaseTime / 0.105))
            if step < spec.rightGrabBridgePoses.count {
                return spec.rightGrabBridgePoses[step]
            }
            return spec.rightGrabBasePose + step - spec.rightGrabBridgePoses.count
        case .satisfied:
            return side < 0 ? spec.leftGrabBasePose + 5 : spec.rightGrabBasePose + 5
        case .returning:
            return returnPose == base && gaze != 0 ? nil : returnPose
        case .finished:
            return nil
        }
    }

    public var gazePoseIndex: Int {
        gaze < 0 ? 26 + Int(-gaze) : Int(gaze)
    }

    public mutating func move(to point: CGPoint) {
        guard acceptsMovement, point.x.isFinite, point.y.isFinite else { return }
        let bounds = area
        let next = CGPoint(
            x: min(bounds.maxX, max(bounds.minX, point.x)),
            y: min(bounds.maxY, max(bounds.minY, point.y))
        )
        if next != target { moved = true }
        let distance = hypot(next.x - dwellOrigin.x, next.y - dwellOrigin.y)
        if distance > 4 {
            if visualAction == .stalk {
                lastPreyPosition = dwellOrigin
                escapeWindow = 0.22
            }
            if escapeWindow > 0 && hypot(next.x - lastPreyPosition.x, next.y - lastPreyPosition.y) >= 24 {
                searchRemaining = 0.85
                escapeWindow = 0
            }
            stillTime = 0
            dwell = 0
            dwellOrigin = next
        }
        if (next.x < 90) != (target.x < 90) { dwell = 0 }
        target = next
        if !canGrab { dwell = 0 }
    }

    public mutating func cancel() {
        guard phase != .returning, phase != .finished else { return }
        let base = side < 0 ? spec.leftBasePose : spec.rightBasePose
        returnPose = pose ?? base
        returnTarget = displayTarget
        releaseExtension = pawExtension
        phase = .returning
        phaseTime = 0
    }

    public mutating func advance(_ seconds: Double) {
        guard seconds.isFinite, seconds > 0 else { return }
        var remaining = min(seconds, 40)
        while remaining > 0 && !isFinished {
            let dt = min(remaining, 1.0 / 120)
            remaining -= dt
            phaseTime += dt
            switch phase {
            case .playing:
                duration += dt
                escapeWindow = max(0, escapeWindow - dt)
                if searchRemaining > 0 {
                    searchRemaining = max(0, searchRemaining - dt)
                    stillTime = 0
                } else if moved {
                    stillTime += dt
                }
                let desiredSide = target.x < 90 ? -1 : 1
                if reach == 0 { side = desiredSide }
                let wantsReach = moved && target.y < 60 && desiredSide == side
                let gazeGoal = wantsReach || reach > 0 ? 0 : Double(desiredSide * 12)
                gaze += min(abs(gazeGoal - gaze), dt * 30) * (gazeGoal >= gaze ? 1 : -1)
                reach = min(5, max(0, reach + (wantsReach && gaze == 0 ? dt : -dt) * 10))
                if canGrab && side == desiredSide && searchRemaining == 0 { dwell += dt } else { dwell = 0 }
                if dwell >= spec.dwellTime && reach >= 5 {
                    phase = .grabbing
                    phaseTime = 0
                } else if duration >= spec.maxDuration {
                    cancel()
                }
            case .grabbing:
                if phaseTime >= spec.grabbingDuration {
                    succeeded = true
                    phase = .satisfied
                    phaseTime = 0
                }
            case .satisfied:
                if phaseTime >= spec.satisfiedDuration {
                    cancel()
                }
            case .returning:
                returnTime += dt
                gaze += min(abs(gaze), dt * 30) * (gaze <= 0 ? 1 : -1)
                if phaseTime >= spec.returnStepSeconds {
                    phaseTime -= spec.returnStepSeconds
                    let base = side < 0 ? spec.leftBasePose : spec.rightBasePose
                    let grabBase = side < 0 ? spec.leftGrabBasePose : spec.rightGrabBasePose
                    let bridge0 = spec.rightGrabBridgePoses.first ?? 24
                    let bridge1 = spec.rightGrabBridgePoses.last ?? 25
                    if side > 0 && returnPose == grabBase {
                        returnPose = bridge1
                    } else if side > 0 && returnPose == bridge1 {
                        returnPose = bridge0
                    } else if side > 0 && returnPose == bridge0 {
                        returnPose = base + 5
                    } else if returnPose >= grabBase {
                        returnPose = returnPose == grabBase ? base + 5 : returnPose - 1
                    } else if returnPose > base {
                        returnPose -= 1
                    } else if gaze == 0 {
                        phase = .finished
                    }
                }
            case .finished:
                break
            }
        }
    }
}
