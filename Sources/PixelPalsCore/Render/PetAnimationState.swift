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
}

/// Renderer-agnostic semantic animation state emitted by `PetBehaviorCoordinator`.
/// Drives Rive State Machine inputs continuously at 60/120fps without frame-index coupling.
public struct PetAnimationState: Equatable, Sendable {
    public let action: SemanticPetAction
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
