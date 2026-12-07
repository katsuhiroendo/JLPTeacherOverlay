import AVFoundation
import CoreImage
import CoreVideo
import Metal
import Vision
import OverlayCore

/// Turns camera frames into the overlay image: person segmentation (Vision), mask compositing and mirroring
/// (Core Image on the GPU). Runs on the camera's video queue; one frame at a time, late frames are dropped.
///
/// Fail-closed: when background removal is on and the mask cannot be made, no image is produced at all, so the
/// room behind the teacher is never shown by accident.
final class VideoProcessor: @unchecked Sendable {
    struct Config: Equatable {
        var removeBackground = true
        var mirror = true
        var quality: SegmentationQuality = .balanced
        var edgeSoftness: Double = 0.4
        var aspect: CGFloat = 3.0 / 4.0      // width ÷ height of the output
        var outputWidth: Int = 560            // pixels
    }

    struct Stats {
        var frames = 0
        var dropped = 0
        var failures = 0
        var totalMs = 0.0
        var segmentMs = 0.0
        var maxMs = 0.0
    }

    enum Output {
        case image(IOSurface, CVPixelBuffer)
        case failed(String)
    }

    private let lock = NSLock()
    private var _config = Config()
    var config: Config {
        get { lock.lock(); defer { lock.unlock() }; return _config }
        set { lock.lock(); _config = newValue; lock.unlock() }
    }

    private let context: CIContext
    private let request = VNGeneratePersonSegmentationRequest()
    private let sequence = VNSequenceRequestHandler()
    private var pool: CVPixelBufferPool?
    private var poolSize = (0, 0)
    private var stats = Stats()
    private var consecutiveFailures = 0

    init() {
        if let device = MTLCreateSystemDefaultDevice() {
            context = CIContext(mtlDevice: device, options: [.cacheIntermediates: false, .name: "overlay"])
        } else {
            context = CIContext(options: [.cacheIntermediates: false])
        }
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
    }

    func takeStats() -> Stats {
        lock.lock(); defer { lock.unlock() }
        let s = stats; stats = Stats(); return s
    }

    func process(_ pixels: CVPixelBuffer) -> Output {
        let started = CACurrentMediaTime()
        let cfg = config
        let source = CIImage(cvPixelBuffer: pixels)
        let crop = Self.centerCrop(source.extent, aspect: cfg.aspect)
        var image = source.cropped(to: crop)
        var segmentMs = 0.0

        if cfg.removeBackground {
            let t0 = CACurrentMediaTime()
            request.qualityLevel = cfg.quality.visionLevel
            do {
                try sequence.perform([request], on: pixels)
            } catch {
                return fail("背景除去に失敗しました：\(error.localizedDescription)")
            }
            guard let maskBuffer = request.results?.first?.pixelBuffer else {
                return fail("背景除去の結果がありません")
            }
            segmentMs = (CACurrentMediaTime() - t0) * 1000
            var mask = CIImage(cvPixelBuffer: maskBuffer)
            // The mask is smaller than the frame: scale it up to the frame, soften the edge a little.
            mask = mask.transformed(by: CGAffineTransform(scaleX: source.extent.width / mask.extent.width,
                                                          y: source.extent.height / mask.extent.height))
            if cfg.edgeSoftness > 0.01 {
                let radius = cfg.edgeSoftness * Double(source.extent.width) / 400
                mask = mask.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: source.extent)
            }
            image = image.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage.empty(),
                kCIInputMaskImageKey: mask.cropped(to: crop),
            ])
        }
        // Move the crop to the origin, scale to the output size, mirror if asked.
        let outW = max(64, cfg.outputWidth)
        let outH = max(64, Int((CGFloat(outW) / cfg.aspect).rounded()))
        let scale = CGFloat(outW) / crop.width
        var t = CGAffineTransform(translationX: -crop.minX, y: -crop.minY).concatenating(CGAffineTransform(scaleX: scale, y: scale))
        if cfg.mirror { t = t.concatenating(CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -CGFloat(outW), y: 0)) }
        image = image.transformed(by: t).cropped(to: CGRect(x: 0, y: 0, width: outW, height: outH))

        guard let target = makeBuffer(width: outW, height: outH), let surface = CVPixelBufferGetIOSurface(target)?.takeUnretainedValue() else {
            return fail("描画用のメモリを確保できませんでした")
        }
        context.render(image, to: target, bounds: CGRect(x: 0, y: 0, width: outW, height: outH), colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        consecutiveFailures = 0
        let ms = (CACurrentMediaTime() - started) * 1000
        lock.lock()
        stats.frames += 1; stats.totalMs += ms; stats.segmentMs += segmentMs; stats.maxMs = max(stats.maxMs, ms)
        lock.unlock()
        return .image(surface, target)
    }

    func noteDropped() { lock.lock(); stats.dropped += 1; lock.unlock() }

    private func fail(_ message: String) -> Output {
        consecutiveFailures += 1
        lock.lock(); stats.failures += 1; lock.unlock()
        return .failed(message)
    }

    private func makeBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if pool == nil || poolSize != (width, height) {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            var newPool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey as String: 4] as CFDictionary, attrs as CFDictionary, &newPool)
            pool = newPool; poolSize = (width, height)
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }

    static func centerCrop(_ extent: CGRect, aspect: CGFloat) -> CGRect {
        if extent.width / extent.height > aspect {
            let w = (extent.height * aspect).rounded()
            return CGRect(x: extent.minX + ((extent.width - w) / 2).rounded(), y: extent.minY, width: w, height: extent.height)
        }
        let h = (extent.width / aspect).rounded()
        return CGRect(x: extent.minX, y: extent.minY + ((extent.height - h) / 2).rounded(), width: extent.width, height: h)
    }
}

extension SegmentationQuality {
    var visionLevel: VNGeneratePersonSegmentationRequest.QualityLevel {
        switch self {
        case .fast: return .fast
        case .balanced: return .balanced
        case .accurate: return .accurate
        }
    }
}
