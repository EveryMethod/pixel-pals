import AppKit
import CoreGraphics
import ImageIO
import PixelPalsCore

public final class CGImageAtlasHandle: AtlasResourceHandle {
    public let cgImage: CGImage
    public let metadata: AtlasImageMetadata

    public init(cgImage: CGImage, metadata: AtlasImageMetadata) {
        self.cgImage = cgImage
        self.metadata = metadata
    }

    public func alpha(atPixelX x: Int, y: Int) -> Double {
        guard x >= 0, y >= 0, x < cgImage.width, y < cgImage.height else { return 0 }
        guard let pixel = cgImage.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return 0 }
        var rgba: [UInt8] = [0, 0, 0, 0]
        guard let context = CGContext(
            data: &rgba,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return 0
        }
        context.setBlendMode(.copy)
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(rgba[3]) / 255.0
    }
}

public final class AppKitAtlasLoader: AtlasBackend {
    private let resourceBundle: Bundle
    private var cachedFeedingPose = -1
    private var cachedFoodIndex = -1
    private var cachedFeedingFrame: CGImage?

    public init(resourceBundle: Bundle = .main) {
        self.resourceBundle = resourceBundle
    }

    public func loadSheet(id: SheetID, spec: SheetSpec) -> AtlasResourceHandle? {
        guard let url = AssetLocator.url(
                  forResource: spec.resourceName,
                  withExtension: spec.fileExtension,
                  bundle: resourceBundle
              ),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let alphaInfo = cgImage.alphaInfo
        let hasAlpha = alphaInfo != .none && alphaInfo != .noneSkipFirst && alphaInfo != .noneSkipLast
        let dummyMeta = AtlasImageMetadata(
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            hasAlpha: hasAlpha,
            topLeftAlpha: 0
        )
        let probeHandle = CGImageAtlasHandle(cgImage: cgImage, metadata: dummyMeta)
        let topLeftAlpha = hasAlpha ? probeHandle.alpha(atPixelX: 0, y: 0) : 1.0
        let meta = AtlasImageMetadata(
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            hasAlpha: hasAlpha,
            topLeftAlpha: topLeftAlpha
        )
        return CGImageAtlasHandle(cgImage: cgImage, metadata: meta)
    }

    public func didEvictSheet(id: SheetID) {
        if id == .feeding || id == .feedingFood {
            clearFeedingCompositeCache()
        }
    }

    public func clearFeedingCompositeCache() {
        cachedFeedingPose = -1
        cachedFoodIndex = -1
        cachedFeedingFrame = nil
    }

    public func frameImage(
        for command: RenderCommand,
        manifest: SequenceManifest,
        atlasManager: AtlasCacheManager
    ) -> CGImage? {
        guard let spec = manifest.sheetSpec(for: command.sheet),
              let handle = atlasManager.acquire(command.sheet) as? CGImageAtlasHandle else {
            return nil
        }

        if command.sheet == .feeding,
           let feedingSpec = manifest.feeding,
           let foodIndex = command.foodOverlayIndex {
            return compositeFeedingFrame(
                bodyHandle: handle,
                bodySpec: spec,
                poseIndex: command.poseIndex,
                foodIndex: foodIndex,
                feedingSpec: feedingSpec,
                atlasManager: atlasManager
            )
        }

        let rect = CGRect(
            x: (command.poseIndex % spec.columns) * spec.cellWidth,
            y: (command.poseIndex / spec.columns) * spec.cellHeight,
            width: spec.cellWidth,
            height: spec.cellHeight
        )
        return handle.cgImage.cropping(to: rect)
    }

    public func alphaAt(
        normalizedX: CGFloat,
        normalizedYFromBottom: CGFloat,
        command: RenderCommand,
        manifest: SequenceManifest,
        atlasManager: AtlasCacheManager
    ) -> Double {
        guard let spec = manifest.sheetSpec(for: command.sheet),
              let handle = atlasManager.acquire(command.sheet) as? CGImageAtlasHandle else {
            return 0
        }
        let localX = min(spec.cellWidth - 1, max(0, Int(normalizedX * CGFloat(spec.cellWidth))))
        let localY = min(spec.cellHeight - 1, max(0, Int((1 - normalizedYFromBottom) * CGFloat(spec.cellHeight))))
        let px = (command.poseIndex % spec.columns) * spec.cellWidth + localX
        let py = (command.poseIndex / spec.columns) * spec.cellHeight + localY
        return handle.alpha(atPixelX: px, y: py)
    }

    private func compositeFeedingFrame(
        bodyHandle: CGImageAtlasHandle,
        bodySpec: SheetSpec,
        poseIndex: Int,
        foodIndex: Int,
        feedingSpec: FeedingSequenceSpec,
        atlasManager: AtlasCacheManager
    ) -> CGImage? {
        if cachedFeedingPose == poseIndex, cachedFoodIndex == foodIndex, let cached = cachedFeedingFrame {
            return cached
        }
        let source = CGRect(
            x: (poseIndex % bodySpec.columns) * bodySpec.cellWidth,
            y: (poseIndex / bodySpec.columns) * bodySpec.cellHeight,
            width: bodySpec.cellWidth,
            height: bodySpec.cellHeight
        )
        guard let body = bodyHandle.cgImage.cropping(to: source) else { return nil }
        var result = body
        let ov = feedingSpec.foodOverlay
        if foodIndex >= 0,
           let foodHandle = atlasManager.acquire(feedingSpec.foodSheet) as? CGImageAtlasHandle,
           let patch = foodHandle.cgImage.cropping(to: CGRect(
               x: (foodIndex % ov.columns) * ov.patchWidth,
               y: (foodIndex / ov.columns) * ov.patchHeight,
               width: ov.patchWidth,
               height: ov.patchHeight
           )),
           let context = CGContext(
               data: nil,
               width: ov.canvasWidth,
               height: ov.canvasHeight,
               bitsPerComponent: 8,
               bytesPerRow: 0,
               space: bodyHandle.cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
           ) {
            // Copy in source pixels before scaling once, so translucent fur has no patch seam.
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(body, in: CGRect(x: 0, y: 0, width: ov.canvasWidth, height: ov.canvasHeight))
            context.draw(patch, in: CGRect(x: ov.destX, y: ov.destY, width: ov.patchWidth, height: ov.patchHeight))
            if let composed = context.makeImage() {
                result = composed
            }
        }
        cachedFeedingPose = poseIndex
        cachedFoodIndex = foodIndex
        cachedFeedingFrame = result
        return result
    }
}
