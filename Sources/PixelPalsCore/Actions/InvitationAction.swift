import Foundation

public struct InvitationAction: Equatable {
    public enum Phase: Equatable {
        case preparing
        case inviting
        case finishing
        case returningEarly
        case finished
    }

    public let spec: InvitationSequenceSpec
    private let loopStartIndex: Int
    private let preparationEnds: [TimeInterval]
    private let invitationLoop: [Int]

    public private(set) var phase: Phase = .preparing
    private var elapsed: TimeInterval = 0
    private var finishIndex = 0
    public private(set) var responded = false

    public init(spec: InvitationSequenceSpec = SequenceManifest.builtInDefault.invitation!) {
        self.spec = spec
        let start = spec.loopStartIndex ?? 0
        self.loopStartIndex = start
        var acc = 0.0
        self.preparationEnds = spec.frames.prefix(start + 1).map { pose in
            if pose >= 0 && pose < spec.preparationPoseDurations.count {
                acc += spec.preparationPoseDurations[pose]
            } else {
                acc += spec.bridgeDuration
            }
            return acc
        }
        self.invitationLoop = spec.loopOffsets.map { start + $0 }
    }

    public var acceptsResponse: Bool {
        !responded && (phase == .preparing || phase == .inviting)
    }

    public var visualPhase: InvitationVisualPhase {
        switch phase {
        case .preparing:
            return .preparing
        case .inviting:
            return .inviting
        case .finishing:
            if responded {
                return finishIndex >= max(0, spec.frames.count - 8) ? .retracting : .responded
            }
            return .retracting
        case .returningEarly:
            return .retracting
        case .finished:
            return .none
        }
    }

    public var frame: Int {
        switch phase {
        case .preparing:
            return preparationEnds.firstIndex { elapsed < $0 } ?? loopStartIndex
        case .inviting:
            guard !invitationLoop.isEmpty else { return loopStartIndex }
            return invitationLoop[Int(elapsed / spec.loopStepSeconds) % invitationLoop.count]
        case .finishing, .returningEarly, .finished:
            return finishIndex
        }
    }

    public var currentPose: Int {
        guard !spec.frames.isEmpty else { return 0 }
        let idx = min(max(0, frame), spec.frames.count - 1)
        return spec.frames[idx]
    }

    public mutating func respond() -> Bool {
        guard acceptsResponse else { return false }
        responded = true
        beginFinishing()
        return true
    }

    public mutating func cancel() {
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

    public mutating func advance(_ seconds: TimeInterval) {
        guard phase != .finished else { return }
        // Cap a stalled timer to one display tick so no pose is skipped.
        elapsed += min(max(0, seconds), 1.0 / 24)
        while true {
            switch phase {
            case .preparing:
                guard let totalPrep = preparationEnds.last, elapsed >= totalPrep else { return }
                elapsed -= totalPrep
                phase = .inviting
            case .inviting:
                guard elapsed >= spec.invitingDuration else { return }
                elapsed -= spec.invitingDuration
                finishIndex = min(spec.frames.count - 1, loopStartIndex + 1)
                phase = .finishing
            case .finishing:
                let pose = spec.frames[finishIndex]
                let duration: TimeInterval
                if pose >= spec.bridgePoseMin {
                    duration = spec.bridgeDuration
                } else if spec.fastFinishPoses.contains(pose) {
                    duration = 0.12
                } else if pose < 15 {
                    duration = responded ? 0.12 : 0.25
                } else if pose < 19 {
                    duration = responded ? 0.32 : 0.4
                } else {
                    duration = 0.16
                }
                guard elapsed >= duration else { return }
                elapsed -= duration
                if finishIndex >= spec.frames.count - 1 {
                    phase = .finished
                    return
                }
                finishIndex += 1
            case .returningEarly:
                guard elapsed >= spec.returnStepSeconds else { return }
                elapsed -= spec.returnStepSeconds
                if finishIndex <= 0 {
                    phase = .finished
                    return
                }
                finishIndex -= 1
            case .finished:
                return
            }
        }
    }
}
