import Foundation
import CoreGraphics

/// Contract constants shared between PixelPalsApp's Rive renderer and `assets/pet.riv`.
/// See `docs/specs/rive-rig-and-state-machine.md` for full layer/input documentation.
public enum RiveContract {
    public static let resourceName = "pet"
    public static let fileExtension = "riv"
    public static let artboardName = "PetArtboard"
    public static let stateMachineName = "PetStateMachine"

    public enum Input {
        public static let action = "action"
        public static let posture = "posture"
        public static let mealPhase = "mealPhase"
        public static let wandPhase = "wandPhase"
        public static let invitePhase = "invitePhase"
        public static let earDirection = "earDirection"
        public static let lookX = "lookX"
        public static let lookY = "lookY"
        public static let mood = "mood"
        public static let foodLevel = "foodLevel"
        public static let isHovering = "isHovering"
        public static let isInviting = "isInviting"
        public static let isWandGrabbing = "isWandGrabbing"
        public static let tapBounce = "tapBounce"
        public static let petStroke = "petStroke"
    }
}

/// Semantic pet action identifiers mapped 1-to-1 to the `action` Number input in `PetStateMachine`.
public enum SemanticPetAction: Int, Equatable, CaseIterable, Sendable {
    case idle = 0
    case petted = 1
    case nuzzle = 2
    case lick = 3
    case feeding = 4
    case expecting = 5
    case play = 6
    case drowsy = 7
    case rest = 8
    case yawn = 9
    case stretch = 10
    case groom = 11
    case invitation = 12
    case tail = 13
    case lookDown = 14
    case shift = 15
    case loaf = 16
    case washFace = 17
    case scratchEar = 18
    case knead = 19
    case stalk = 20
    case missedPounce = 21
    case sideRestLeft = 22
    case sideRestRight = 23
    case stretchRight = 24
}

/// Physical weight-bearing resting posture maintained explicitly by `PetBehaviorCoordinator`.
public enum RestingPosture: Int, Equatable, CaseIterable, Sendable {
    case seated = 0
    case standing = 1
    case loafed = 2
    case sideRestLeft = 3
    case sideRestRight = 4
    case crouched = 5
    case curled = 6
}

/// Causal sub-phase of a coordinated meal (`SemanticPetAction.feeding`), locking visual head dip/pickup/chew/exit
/// 1-to-1 to `foodLevel` kibble deductions and guaranteeing zero empty-bowl head-burying.
public enum FeedingVisualPhase: Int, Equatable, CaseIterable, Sendable {
    case none = 0
    case approachingAndSniffing = 1
    case dippingToPickUp = 2
    case liftingAndChewing = 3
    case finishingLastChew = 4
    case leavingBowl = 5
}

/// Physical hunting phase during interactive wand play (`SemanticPetAction.play` / `.stalk` / `.missedPounce`).
public enum WandVisualPhase: Int, Equatable, CaseIterable, Sendable {
    case none = 0
    case probing = 1
    case crouching = 2
    case pouncing = 3
    case satisfied = 4
    case releasing = 5
}

/// Four-stage trusted companionship invitation phase (`SemanticPetAction.invitation`).
public enum InvitationVisualPhase: Int, Equatable, CaseIterable, Sendable {
    case none = 0
    case preparing = 1
    case inviting = 2
    case responded = 3
    case retracting = 4
}

/// Renderer-agnostic semantic animation state emitted by `PetBehaviorCoordinator`.
/// Drives Rive State Machine inputs continuously at 60/120fps without frame-index coupling.
public struct PetAnimationState: Equatable, Sendable {
    public let action: SemanticPetAction
    public let posture: RestingPosture
    public let mealPhase: FeedingVisualPhase
    public let wandPhase: WandVisualPhase
    public let invitePhase: InvitationVisualPhase
    public let mood: Double
    public let foodLevel: Double
    public let isHovering: Bool
    public let isInviting: Bool
    public let isWandGrabbing: Bool
    /// Normalized look vector in `-100...100` (X: left->right, Y: top->bottom) when driven by wand play.
    public let wandLookX: Double?
    public let wandLookY: Double?
    /// Monotonic trigger counters; an increase tells the Rive renderer to fire the corresponding trigger.
    public let bounceCount: Int
    public let petStrokeCount: Int

    public init(
        action: SemanticPetAction = .idle,
        posture: RestingPosture = .seated,
        mealPhase: FeedingVisualPhase = .none,
        wandPhase: WandVisualPhase = .none,
        invitePhase: InvitationVisualPhase = .none,
        mood: Double = 35,
        foodLevel: Double = 100,
        isHovering: Bool = false,
        isInviting: Bool = false,
        isWandGrabbing: Bool = false,
        wandLookX: Double? = nil,
        wandLookY: Double? = nil,
        bounceCount: Int = 0,
        petStrokeCount: Int = 0
    ) {
        self.action = action
        self.posture = posture
        self.mealPhase = mealPhase
        self.wandPhase = wandPhase
        self.invitePhase = invitePhase
        self.mood = mood
        self.foodLevel = foodLevel
        self.isHovering = isHovering
        self.isInviting = isInviting
        self.isWandGrabbing = isWandGrabbing
        self.wandLookX = wandLookX
        self.wandLookY = wandLookY
        self.bounceCount = bounceCount
        self.petStrokeCount = petStrokeCount
    }
}
