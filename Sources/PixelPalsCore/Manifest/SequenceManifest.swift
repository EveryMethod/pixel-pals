import Foundation
import CoreGraphics

public enum SheetID: String, Codable, CaseIterable, Hashable {
    case idle
    case gaze
    case quiet
    case leisure
    case petted
    case lick
    case nuzzle
    case feeding
    case feedingFood
    case invitation
    case play
}

public enum AtlasResidencyTier: String, Codable, Equatable {
    case resident
    case onDemand
}

public struct SheetSpec: Codable, Equatable {
    public let resourceName: String
    public let fileExtension: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let columns: Int
    public let cellWidth: Int
    public let cellHeight: Int
    public let tier: AtlasResidencyTier
    public let requiresTransparentCorner: Bool
    public let requiredCompanion: SheetID?

    public init(
        resourceName: String,
        fileExtension: String = "png",
        pixelWidth: Int,
        pixelHeight: Int,
        columns: Int,
        cellWidth: Int,
        cellHeight: Int,
        tier: AtlasResidencyTier,
        requiresTransparentCorner: Bool = true,
        requiredCompanion: SheetID? = nil
    ) {
        self.resourceName = resourceName
        self.fileExtension = fileExtension
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.columns = columns
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.tier = tier
        self.requiresTransparentCorner = requiresTransparentCorner
        self.requiredCompanion = requiredCompanion
    }

    public var isValid: Bool {
        guard !resourceName.isEmpty,
              pixelWidth > 0, pixelHeight > 0,
              columns > 0, cellWidth > 0, cellHeight > 0,
              pixelWidth == columns * cellWidth,
              pixelHeight % cellHeight == 0 else {
            return false
        }
        return true
    }

    public var rows: Int { cellHeight > 0 ? pixelHeight / cellHeight : 0 }
    public var cellCapacity: Int { columns * rows }
}

public struct SimpleSequenceSpec: Codable, Equatable {
    public let sheet: SheetID
    public let frames: [Int]
    public let ticks: [Int]

    public init(sheet: SheetID, frames: [Int], ticks: [Int]) {
        self.sheet = sheet
        self.frames = frames
        self.ticks = ticks
    }
}

public struct QuietSequenceSpec: Codable, Equatable {
    public let sheet: SheetID
    public let breathingFrames: [Int]
    public let breathingTicksPerFrame: Int
    public let quietAFrames: [Int]
    public let quietBFrames: [Int]
    public let quietTicksPerFrame: Int

    public init(
        sheet: SheetID,
        breathingFrames: [Int],
        breathingTicksPerFrame: Int,
        quietAFrames: [Int],
        quietBFrames: [Int],
        quietTicksPerFrame: Int
    ) {
        self.sheet = sheet
        self.breathingFrames = breathingFrames
        self.breathingTicksPerFrame = breathingTicksPerFrame
        self.quietAFrames = quietAFrames
        self.quietBFrames = quietBFrames
        self.quietTicksPerFrame = quietTicksPerFrame
    }
}

public struct FoodOverlaySpec: Codable, Equatable {
    public let patchWidth: Int
    public let patchHeight: Int
    public let columns: Int
    public let destX: Int
    public let destY: Int
    public let canvasWidth: Int
    public let canvasHeight: Int

    public init(
        patchWidth: Int,
        patchHeight: Int,
        columns: Int,
        destX: Int,
        destY: Int,
        canvasWidth: Int,
        canvasHeight: Int
    ) {
        self.patchWidth = patchWidth
        self.patchHeight = patchHeight
        self.columns = columns
        self.destX = destX
        self.destY = destY
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
    }
}

public struct FeedingSequenceSpec: Codable, Equatable {
    public let sheet: SheetID
    public let foodSheet: SheetID
    public let entryCount: Int
    public let cycleCount: Int
    public let coreLast: Int
    public let bites: Int
    public let lastBiteCount: Int
    public let consumedPhase: Int
    public let ticksPerFrame: Int
    public let expectingPeakFrame: Int
    public let expectingTicksPerFrame: Int
    public let foodOverlay: FoodOverlaySpec

    public var recoveryStart: Int { entryCount + cycleCount }

    public var feedingFrames: [Int] {
        guard entryCount > 0, cycleCount > 0, bites > 0, lastBiteCount > 0, coreLast >= recoveryStart else {
            return []
        }
        return Array(0..<entryCount)
            + (0..<bites).flatMap { bite in
                let count = bite == bites - 1 ? lastBiteCount : cycleCount
                return (0..<count).map { entryCount + $0 }
            }
            + Array(recoveryStart...coreLast)
    }

    public var feedingPortions: [Int] {
        guard entryCount > 0, cycleCount > 0, bites > 0, lastBiteCount > 0, coreLast >= recoveryStart else {
            return []
        }
        return Array(repeating: 0, count: entryCount)
            + (0..<bites).flatMap { bite in
                let count = bite == bites - 1 ? lastBiteCount : cycleCount
                return (0..<count).map { $0 < consumedPhase ? bite : bite + 1 }
            }
            + Array(repeating: bites, count: coreLast - recoveryStart + 1)
    }

    public var expectingFrames: [Int] {
        guard expectingPeakFrame > 0 else { return [0] }
        return Array(0...expectingPeakFrame) + Array((0..<expectingPeakFrame).reversed())
    }

    public func foodOverlayIndex(forPlayIndex playIndex: Int) -> Int? {
        let frames = feedingFrames
        let portions = feedingPortions
        guard playIndex >= 0, playIndex < frames.count, playIndex < portions.count else { return nil }
        let pose = frames[playIndex]
        let phase = pose - entryCount
        guard (0..<cycleCount).contains(phase) else { return nil }
        return portions[playIndex] * cycleCount + phase
    }
}

public struct LeisureTrackSpec: Codable, Equatable {
    public let sheet: SheetID
    public let frames: [Int]
    public let baseTicks: Int
    public let holdTicksByIndex: [String: Int]
    public let earlyReturnMaxIndex: Int?

    public init(
        sheet: SheetID,
        frames: [Int],
        baseTicks: Int,
        holdTicksByIndex: [String: Int] = [:],
        earlyReturnMaxIndex: Int? = nil
    ) {
        self.sheet = sheet
        self.frames = frames
        self.baseTicks = baseTicks
        self.holdTicksByIndex = holdTicksByIndex
        self.earlyReturnMaxIndex = earlyReturnMaxIndex
    }

    public func holdTicks(at frameIndex: Int) -> Int? {
        holdTicksByIndex[String(frameIndex)]
    }
}

public struct InvitationSequenceSpec: Codable, Equatable {
    public let sheet: SheetID
    public let frames: [Int]
    public let loopStartPose: Int
    public let loopOffsets: [Int]
    public let loopStepSeconds: TimeInterval
    public let invitingDuration: TimeInterval
    public let returnStepSeconds: TimeInterval
    public let preparationPoseDurations: [TimeInterval]
    public let bridgeDuration: TimeInterval
    public let bridgePoseMin: Int
    public let fastFinishPoses: [Int]

    public var loopStartIndex: Int? {
        frames.firstIndex(of: loopStartPose)
    }
}

public struct WandSequenceSpec: Codable, Equatable {
    public let sheet: SheetID
    public let gazeSheet: SheetID
    public let areaX: Double
    public let areaY: Double
    public let areaWidth: Double
    public let areaHeight: Double
    public let dwellTime: TimeInterval
    public let maxDuration: TimeInterval
    public let grabbingDuration: TimeInterval
    public let satisfiedDuration: TimeInterval
    public let returnStepSeconds: TimeInterval
    public let leftBasePose: Int
    public let rightBasePose: Int
    public let leftGrabBasePose: Int
    public let rightGrabBasePose: Int
    public let rightGrabBridgePoses: [Int]

    public var area: CGRect {
        CGRect(x: areaX, y: areaY, width: areaWidth, height: areaHeight)
    }
}

public enum ManifestActionKey: String, Hashable, CaseIterable {
    case idle
    case quiet
    case petted
    case lick
    case nuzzle
    case feeding
    case invitation
    case wand
    case leisureTail
    case leisureLookDown
    case leisureShift
    case leisureYawn
    case leisureStretch
    case leisureGroom
    case leisureRest
    case leisureDrowsy
}

public struct SequenceManifest: Equatable {
    public struct RawPayload: Codable {
        public let version: Int
        public let tickRateHz: Double
        public let sheets: [String: SheetSpec]
        public let idle: SimpleSequenceSpec?
        public let quiet: QuietSequenceSpec?
        public let petted: SimpleSequenceSpec?
        public let lick: SimpleSequenceSpec?
        public let nuzzle: SimpleSequenceSpec?
        public let feeding: FeedingSequenceSpec?
        public let leisure: [String: LeisureTrackSpec]?
        public let invitation: InvitationSequenceSpec?
        public let wand: WandSequenceSpec?
    }

    public let version: Int
    public let tickRateHz: Double
    public let sheets: [SheetID: SheetSpec]
    public let idle: SimpleSequenceSpec?
    public let quiet: QuietSequenceSpec?
    public let petted: SimpleSequenceSpec?
    public let lick: SimpleSequenceSpec?
    public let nuzzle: SimpleSequenceSpec?
    public let feeding: FeedingSequenceSpec?
    public let leisure: [String: LeisureTrackSpec]
    public let invitation: InvitationSequenceSpec?
    public let wand: WandSequenceSpec?
    public let validationErrors: [ManifestActionKey: String]
    public let sheetErrors: [SheetID: String]
    public let globalError: String?

    public func isActionValid(_ key: ManifestActionKey) -> Bool {
        globalError == nil && validationErrors[key] == nil
    }

    public func sheetSpec(for id: SheetID) -> SheetSpec? {
        guard sheetErrors[id] == nil else { return nil }
        return sheets[id]
    }

    public static func load(from url: URL) -> SequenceManifest {
        guard let data = try? Data(contentsOf: url) else {
            return .failed("动画清单缺失或无法读取：\(url.lastPathComponent)")
        }
        return parse(data: data)
    }

    public static func failed(_ reason: String) -> SequenceManifest {
        var actionErrors: [ManifestActionKey: String] = [:]
        for key in ManifestActionKey.allCases {
            actionErrors[key] = reason
        }
        return SequenceManifest(
            version: 0,
            tickRateHz: 24,
            sheets: [:],
            idle: nil,
            quiet: nil,
            petted: nil,
            lick: nil,
            nuzzle: nil,
            feeding: nil,
            leisure: [:],
            invitation: nil,
            wand: nil,
            validationErrors: actionErrors,
            sheetErrors: [:],
            globalError: reason
        )
    }

    public static func parse(data: Data) -> SequenceManifest {
        let raw: RawPayload
        do {
            raw = try JSONDecoder().decode(RawPayload.self, from: data)
        } catch {
            return .failed("动画清单格式错误：\(error.localizedDescription)")
        }

        guard raw.version == 1 else {
            return .failed("不支持的动画清单版本：\(raw.version)")
        }
        guard raw.tickRateHz.isFinite, raw.tickRateHz > 0 else {
            return .failed("动画清单帧率配置无效")
        }

        var sheets: [SheetID: SheetSpec] = [:]
        var sheetErrors: [SheetID: String] = [:]
        for (key, spec) in raw.sheets {
            guard let id = SheetID(rawValue: key) else { continue }
            if spec.isValid {
                sheets[id] = spec
            } else {
                sheetErrors[id] = "图集 \(key) 网格维度无效"
            }
        }
        for id in SheetID.allCases where sheets[id] == nil && sheetErrors[id] == nil {
            sheetErrors[id] = "图集 \(id.rawValue) 未在清单中定义"
        }

        var actionErrors: [ManifestActionKey: String] = [:]

        func validateFrames(_ frames: [Int], sheet: SheetID) -> String? {
            guard !frames.isEmpty else { return "帧序列为空" }
            guard let spec = sheets[sheet] else {
                return sheetErrors[sheet] ?? "缺少图集 \(sheet.rawValue)"
            }
            let capacity = spec.cellCapacity
            for frame in frames where frame < 0 || frame >= capacity {
                return "帧索引 \(frame) 超出图集 \(sheet.rawValue) 容量 \(capacity)"
            }
            return nil
        }

        func validateSimple(_ spec: SimpleSequenceSpec?, key: ManifestActionKey) -> SimpleSequenceSpec? {
            guard let spec else {
                actionErrors[key] = "缺少 \(key.rawValue) 序列配置"
                return nil
            }
            if let error = validateFrames(spec.frames, sheet: spec.sheet) {
                actionErrors[key] = error
                return nil
            }
            guard spec.ticks.count == spec.frames.count, spec.ticks.allSatisfy({ $0 > 0 }) else {
                actionErrors[key] = "\(key.rawValue) 帧节拍数量或数值无效"
                return nil
            }
            return spec
        }

        let validIdle = validateSimple(raw.idle, key: .idle)
        let validPetted = validateSimple(raw.petted, key: .petted)
        let validLick = validateSimple(raw.lick, key: .lick)
        let validNuzzle = validateSimple(raw.nuzzle, key: .nuzzle)

        var validQuiet: QuietSequenceSpec?
        if let q = raw.quiet {
            if let err = validateFrames(q.breathingFrames, sheet: q.sheet)
                ?? validateFrames(q.quietAFrames, sheet: q.sheet)
                ?? validateFrames(q.quietBFrames, sheet: q.sheet) {
                actionErrors[.quiet] = err
            } else if q.breathingTicksPerFrame <= 0 || q.quietTicksPerFrame <= 0 {
                actionErrors[.quiet] = "安静序列节拍配置无效"
            } else {
                validQuiet = q
            }
        } else {
            actionErrors[.quiet] = "缺少安静序列配置"
        }

        var validFeeding: FeedingSequenceSpec?
        if let f = raw.feeding {
            if f.entryCount <= 0 || f.cycleCount <= 0 || f.bites <= 0 || f.lastBiteCount <= 0
                || f.ticksPerFrame <= 0 || f.expectingTicksPerFrame <= 0
                || f.coreLast < f.recoveryStart || f.consumedPhase < 0 || f.consumedPhase > f.cycleCount
                || f.expectingPeakFrame <= 0 || f.expectingPeakFrame > f.coreLast {
                actionErrors[.feeding] = "喂食序列参数越界"
            } else if let sheetErr = validateFrames(f.feedingFrames, sheet: f.sheet) {
                actionErrors[.feeding] = sheetErr
            } else if let foodSpec = sheets[f.foodSheet] {
                let ov = f.foodOverlay
                let requiredFoodCells = (f.bites + 1) * f.cycleCount
                if ov.patchWidth <= 0 || ov.patchHeight <= 0 || ov.columns <= 0
                    || ov.destX < 0 || ov.destY < 0
                    || ov.destX + ov.patchWidth > ov.canvasWidth
                    || ov.destY + ov.patchHeight > ov.canvasHeight
                    || ov.patchWidth != foodSpec.cellWidth
                    || ov.patchHeight != foodSpec.cellHeight
                    || ov.columns != foodSpec.columns
                    || foodSpec.cellCapacity < requiredFoodCells {
                    actionErrors[.feeding] = "喂食食物补丁尺寸或容量不匹配"
                } else {
                    validFeeding = f
                }
            } else {
                actionErrors[.feeding] = sheetErrors[f.foodSheet] ?? "缺少喂食食物图集"
            }
        } else {
            actionErrors[.feeding] = "缺少喂食序列配置"
        }

        let leisureMap: [(String, ManifestActionKey)] = [
            ("tail", .leisureTail),
            ("lookDown", .leisureLookDown),
            ("shift", .leisureShift),
            ("yawn", .leisureYawn),
            ("stretch", .leisureStretch),
            ("groom", .leisureGroom),
            ("rest", .leisureRest),
            ("drowsy", .leisureDrowsy)
        ]
        var validLeisure: [String: LeisureTrackSpec] = [:]
        for (name, key) in leisureMap {
            guard let track = raw.leisure?[name] else {
                actionErrors[key] = "缺少休闲序列 \(name)"
                continue
            }
            if let err = validateFrames(track.frames, sheet: track.sheet) {
                actionErrors[key] = err
                continue
            }
            guard track.baseTicks > 0 else {
                actionErrors[key] = "休闲序列 \(name) 基础节拍无效"
                continue
            }
            var holdValid = true
            for (idxStr, ticks) in track.holdTicksByIndex {
                guard let idx = Int(idxStr), idx >= 0, idx < track.frames.count, ticks > 0 else {
                    holdValid = false
                    break
                }
            }
            if !holdValid {
                actionErrors[key] = "休闲序列 \(name) 定格帧索引或节拍越界"
                continue
            }
            if let earlyMax = track.earlyReturnMaxIndex, !(0..<track.frames.count).contains(earlyMax) {
                actionErrors[key] = "休闲序列 \(name) 提前返回索引越界"
                continue
            }
            validLeisure[name] = track
        }

        var validInvitation: InvitationSequenceSpec?
        if let inv = raw.invitation {
            if let err = validateFrames(inv.frames, sheet: inv.sheet) {
                actionErrors[.invitation] = err
            } else if let loopStart = inv.loopStartIndex,
                      !inv.loopOffsets.isEmpty,
                      inv.loopStepSeconds > 0,
                      inv.invitingDuration > 0,
                      inv.returnStepSeconds > 0,
                      inv.bridgeDuration > 0,
                      inv.preparationPoseDurations.allSatisfy({ $0 > 0 }),
                      inv.loopOffsets.allSatisfy({ loopStart + $0 >= 0 && loopStart + $0 < inv.frames.count }) {
                validInvitation = inv
            } else {
                actionErrors[.invitation] = "亲近邀请序列循环或节拍配置无效"
            }
        } else {
            actionErrors[.invitation] = "缺少亲近邀请序列配置"
        }

        var validWand: WandSequenceSpec?
        if let wand = raw.wand {
            if let playSpec = sheets[wand.sheet], let gazeSpec = sheets[wand.gazeSheet] {
                let requiredPlayPoses = [
                    wand.leftBasePose, wand.leftBasePose + 5,
                    wand.rightBasePose, wand.rightBasePose + 5,
                    wand.leftGrabBasePose, wand.leftGrabBasePose + 5,
                    wand.rightGrabBasePose, wand.rightGrabBasePose + 5
                ] + wand.rightGrabBridgePoses
                let maxPlay = requiredPlayPoses.max() ?? -1
                let minPlay = requiredPlayPoses.min() ?? -1
                if minPlay < 0 || maxPlay >= playSpec.cellCapacity
                    || gazeSpec.cellCapacity <= 38
                    || wand.rightGrabBridgePoses.count != 2
                    || wand.areaWidth <= 0 || wand.areaHeight <= 0
                    || wand.dwellTime <= 0 || wand.maxDuration <= 0
                    || wand.grabbingDuration <= 0 || wand.satisfiedDuration <= 0
                    || wand.returnStepSeconds <= 0 {
                    actionErrors[.wand] = "逗猫棒序列帧索引或区域配置越界"
                } else {
                    validWand = wand
                }
            } else {
                actionErrors[.wand] = "缺少逗猫棒或注视图集"
            }
        } else {
            actionErrors[.wand] = "缺少逗猫棒序列配置"
        }

        return SequenceManifest(
            version: raw.version,
            tickRateHz: raw.tickRateHz,
            sheets: sheets,
            idle: validIdle,
            quiet: validQuiet,
            petted: validPetted,
            lick: validLick,
            nuzzle: validNuzzle,
            feeding: validFeeding,
            leisure: validLeisure,
            invitation: validInvitation,
            wand: validWand,
            validationErrors: actionErrors,
            sheetErrors: sheetErrors,
            globalError: nil
        )
    }

    public static let builtInDefault: SequenceManifest = {
        let restRising = [157, 185, 158, 159, 160, 161, 162, 163, 164, 165, 166, 169, 182, 183, 184, 186, 187]
        let restFrames = [144] + restRising.reversed() + [155, 156] + restRising + [167]
        let stretchFrames = [96, 174] + Array(97...106) + [170, 107, 108, 171] + Array(109...118) + [175, 119]
        let groomFrames = [120, 121, 122, 123, 124, 125, 172, 126, 127, 173, 128, 129, 130, 131, 176, 132, 133, 134, 135, 136, 137, 138, 139, 177, 140, 141, 142, 143]
        let pettedFrames = [0, 1, 2, 3, 4, 5, 6, 29, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 30, 20, 21, 31, 22, 23, 24, 25, 26, 27, 28]
        let pettedPoseTicks = [3, 3, 3, 3, 3, 2, 2, 2, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 2, 2, 2, 3, 3, 3, 3, 3, 3]
        let lickFrames = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 26, 17, 18, 19, 20, 21, 22, 23, 24, 25]
        let lickPoseTicks = [4, 4, 4, 4, 4, 4, 4, 4, 2, 2, 2, 2, 2, 2, 2, 2, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3]
        let nuzzleFrames = [0, 1, 2, 3, 4, 5, 18, 6, 7, 8, 9, 18, 10, 11, 12, 13, 14, 15, 16, 17]
        let nuzzlePoseTicks = [3, 3, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 3, 3, 4, 4, 4]
        let raw = RawPayload(
            version: 1,
            tickRateHz: 24,
            sheets: [
                "idle": SheetSpec(resourceName: "idle", pixelWidth: 1536, pixelHeight: 1024, columns: 6, cellWidth: 256, cellHeight: 256, tier: .resident),
                "gaze": SheetSpec(resourceName: "gaze", pixelWidth: 1536, pixelHeight: 2304, columns: 6, cellWidth: 256, cellHeight: 256, tier: .resident),
                "quiet": SheetSpec(resourceName: "quiet", pixelWidth: 1536, pixelHeight: 3072, columns: 6, cellWidth: 256, cellHeight: 256, tier: .resident),
                "leisure": SheetSpec(resourceName: "leisure", pixelWidth: 1536, pixelHeight: 8192, columns: 6, cellWidth: 256, cellHeight: 256, tier: .onDemand),
                "petted": SheetSpec(resourceName: "petted", pixelWidth: 1536, pixelHeight: 1536, columns: 6, cellWidth: 256, cellHeight: 256, tier: .onDemand),
                "lick": SheetSpec(resourceName: "lick", pixelWidth: 1536, pixelHeight: 1280, columns: 6, cellWidth: 256, cellHeight: 256, tier: .onDemand),
                "nuzzle": SheetSpec(resourceName: "nuzzle", pixelWidth: 1536, pixelHeight: 1024, columns: 6, cellWidth: 256, cellHeight: 256, tier: .onDemand),
                "feeding": SheetSpec(resourceName: "feeding", pixelWidth: 1536, pixelHeight: 9472, columns: 6, cellWidth: 256, cellHeight: 256, tier: .onDemand, requiredCompanion: .feedingFood),
                "feedingFood": SheetSpec(resourceName: "feeding-food", pixelWidth: 2048, pixelHeight: 888, columns: 32, cellWidth: 64, cellHeight: 24, tier: .onDemand, requiresTransparentCorner: false),
                "invitation": SheetSpec(resourceName: "invitation", pixelWidth: 1920, pixelHeight: 2560, columns: 6, cellWidth: 320, cellHeight: 320, tier: .onDemand),
                "play": SheetSpec(resourceName: "play", pixelWidth: 1536, pixelHeight: 1280, columns: 6, cellWidth: 256, cellHeight: 256, tier: .onDemand)
            ],
            idle: SimpleSequenceSpec(
                sheet: .idle,
                frames: Array(0..<24),
                ticks: [12, 2, 2, 2, 2, 2, 2, 2, 3, 6, 6, 6, 6, 2, 2, 2, 2, 3, 2, 2, 2, 2, 2, 4]
            ),
            quiet: QuietSequenceSpec(
                sheet: .quiet,
                breathingFrames: Array(0..<24),
                breathingTicksPerFrame: 3,
                quietAFrames: Array(24..<48),
                quietBFrames: Array(48..<72),
                quietTicksPerFrame: 2
            ),
            petted: SimpleSequenceSpec(sheet: .petted, frames: pettedFrames, ticks: pettedFrames.map { $0 < 29 ? pettedPoseTicks[$0] : 2 }),
            lick: SimpleSequenceSpec(sheet: .lick, frames: lickFrames, ticks: lickFrames.map { $0 < 26 ? lickPoseTicks[$0] : 2 }),
            nuzzle: SimpleSequenceSpec(sheet: .nuzzle, frames: nuzzleFrames, ticks: nuzzleFrames.map { $0 < 18 ? nuzzlePoseTicks[$0] : 2 }),
            feeding: FeedingSequenceSpec(
                sheet: .feeding, foodSheet: .feedingFood,
                entryCount: 82, cycleCount: 73, coreLast: 220, bites: 15, lastBiteCount: 38, consumedPhase: 7,
                ticksPerFrame: 1, expectingPeakFrame: 49, expectingTicksPerFrame: 1,
                foodOverlay: FoodOverlaySpec(patchWidth: 64, patchHeight: 24, columns: 32, destX: 88, destY: 28, canvasWidth: 256, canvasHeight: 256)
            ),
            leisure: [
                "tail": LeisureTrackSpec(sheet: .leisure, frames: Array(0..<24), baseTicks: 2),
                "lookDown": LeisureTrackSpec(sheet: .leisure, frames: Array(24..<48), baseTicks: 3, holdTicksByIndex: ["10": 12]),
                "shift": LeisureTrackSpec(sheet: .leisure, frames: Array(48..<72), baseTicks: 3),
                "yawn": LeisureTrackSpec(sheet: .leisure, frames: Array(72..<96), baseTicks: 3, holdTicksByIndex: ["10": 6]),
                "stretch": LeisureTrackSpec(sheet: .leisure, frames: stretchFrames, baseTicks: 4, holdTicksByIndex: ["13": 12]),
                "groom": LeisureTrackSpec(sheet: .leisure, frames: groomFrames, baseTicks: 4),
                "rest": LeisureTrackSpec(sheet: .leisure, frames: restFrames, baseTicks: 2, holdTicksByIndex: ["18": 720], earlyReturnMaxIndex: 18),
                "drowsy": LeisureTrackSpec(sheet: .quiet, frames: Array(24..<48), baseTicks: 3, holdTicksByIndex: ["10": 96], earlyReturnMaxIndex: 11)
            ],
            invitation: InvitationSequenceSpec(
                sheet: .invitation,
                frames: [0, 34, 1, 35, 2, 3, 36, 4, 37, 5, 38, 6, 7, 39, 8, 9, 40, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 41, 22, 42, 24, 43, 26, 25, 27, 44, 28, 45, 29, 46, 30, 47, 31, 32, 34, 33],
                loopStartPose: 10,
                loopOffsets: [0, 1, 2, 3, 4, 3, 2, 1],
                loopStepSeconds: 0.25,
                invitingDuration: 8.0,
                returnStepSeconds: 0.16,
                preparationPoseDurations: [0.11, 0.11, 0.22, 0.11, 0.22, 0.22, 0.11, 0.22, 0.22, 0.22, 0.22],
                bridgeDuration: 2.0 / 24,
                bridgePoseMin: 34,
                fastFinishPoses: [20, 22, 27, 28]
            ),
            wand: WandSequenceSpec(
                sheet: .play, gazeSheet: .gaze,
                areaX: 18, areaY: 8, areaWidth: 144, areaHeight: 112,
                dwellTime: 0.8, maxDuration: 30.0, grabbingDuration: 0.84, satisfiedDuration: 0.7, returnStepSeconds: 0.10,
                leftBasePose: 0, rightBasePose: 6, leftGrabBasePose: 12, rightGrabBasePose: 18, rightGrabBridgePoses: [24, 25]
            )
        )
        let data = try! JSONEncoder().encode(raw)
        return parse(data: data)
    }()
}
