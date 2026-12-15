import Foundation

public struct LeisureAction: Equatable {
    public enum Kind: String, CaseIterable, Equatable {
        case tail
        case lookDown
        case shift
        case yawn
        case stretch
        case groom
        case rest
        case drowsy

        case loaf
        case washFace
        case scratchEar
        case knead
        case sideRestLeft
        case sideRestRight
        case stretchRight

        // Legacy sheets supply pacing and a related fallback pose for each Rive timeline.
        var spriteKind: Self {
            switch self {
            case .loaf, .sideRestLeft, .sideRestRight: return .rest
            case .washFace, .scratchEar: return .groom
            case .stretchRight: return .stretch
            case .knead: return .shift
            default: return self
            }
        }

        public var manifestKey: ManifestActionKey {
            switch self {
            case .tail: return .leisureTail
            case .lookDown: return .leisureLookDown
            case .shift, .knead: return .leisureShift
            case .yawn: return .leisureYawn
            case .stretch, .stretchRight: return .leisureStretch
            case .groom, .washFace, .scratchEar: return .leisureGroom
            case .rest, .loaf, .sideRestLeft, .sideRestRight: return .leisureRest
            case .drowsy: return .leisureDrowsy
            }
        }
    }

    public let kind: Kind
    public let track: LeisureTrackSpec
    public private(set) var frame = 0
    public private(set) var isFinished = false
    public private(set) var returningEarly = false

    public init(kind: Kind, track: LeisureTrackSpec) {
        self.kind = kind
        self.track = track
    }

    public var sheet: SheetID { track.sheet }

    public var currentPose: Int {
        guard !track.frames.isEmpty else { return 0 }
        let clamped = min(max(0, frame), track.frames.count - 1)
        return track.frames[clamped]
    }

    public var frameTicks: Int {
        guard !returningEarly else { return track.baseTicks }
        if let hold = track.holdTicks(at: frame) {
            return hold
        }
        return track.baseTicks
    }

    public var isLongHoldFrame: Bool {
        !returningEarly && frameTicks >= 24
    }

    public mutating func wake() {
        if let maxIndex = track.earlyReturnMaxIndex, frame <= maxIndex {
            returningEarly = true
        }
    }

    public mutating func advanceFrame() {
        guard !isFinished else { return }
        if returningEarly {
            if frame == 0 {
                isFinished = true
            } else {
                frame -= 1
            }
        } else if frame >= track.frames.count - 1 {
            isFinished = true
        } else {
            frame += 1
        }
    }
}
