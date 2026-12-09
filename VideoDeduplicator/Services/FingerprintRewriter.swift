import Foundation
import AVFoundation
import CoreImage
import CoreVideo

enum RewriteError: LocalizedError {
    case noVideoTrack
    case invalidDuration
    case readerFailed
    case writerFailed
    case poolUnavailable
    case encodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:          return "没有找到视频轨道"
        case .invalidDuration:       return "视频时长异常"
        case .readerFailed:          return "读取器创建失败"
        case .writerFailed:          return "写入器创建失败"
        case .poolUnavailable:       return "像素缓冲池不可用"
        case .encodingFailed(let m): return "编码失败：\(m)"
        }
    }
}

/// 指纹改写引擎
///
/// 三层扰动：
/// 1. 画面：镜像 / 中心裁剪缩放 / 微旋转 / 调色 / 噪点 / 模糊画布
/// 2. 音频：整体变速改变音画时序 + 重采样重编码（44.1k / AAC 96k）
/// 3. 封装：去头尾、去元数据、重设码率与 GOP、重新编码 H.264
actor FingerprintRewriter {

    func rewrite(input: URL,
                 output: URL,
                 options: ProcessingOptions,
                 progress: ((Double) -> Void)? = nil) async throws {

        let source = AVURLAsset(url: input)
        guard let videoTrack = source.tracks(withMediaType: .video).first else {
            throw RewriteError.noVideoTrack
        }

        let totalSeconds = CMTimeGetSeconds(source.duration)
        guard totalSeconds > 0.6 else { throw RewriteError.invalidDuration }

        // 1) 去头尾（各不超过总长的 10%）
        let head = min(max(options.trimHead, 0), totalSeconds * 0.1)
        let tail = min(max(options.trimTail, 0), totalSeconds * 0.1)
        let start = CMTime(seconds: head, preferredTimescale: 600)
        let end = CMTime(seconds: totalSeconds - tail, preferredTimescale: 600)
        let range = CMTimeRange(start: start, end: end)

        let composition = AVMutableComposition()
        guard let compVideo = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw RewriteError.readerFailed }
        try compVideo.insertTimeRange(range, of: videoTrack, at: .zero)
        compVideo.preferredTransform = videoTrack.preferredTransform

        if let audioTrack = source.tracks(withMediaType: .audio).first {
            if let compAudio = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
            ) {
                try? compAudio.insertTimeRange(range, of: audioTrack, at: .zero)
            }
        }

        // 2) 变速：直接缩放 composition 的时间轴，音画一起变
        let speed = max(0.8, min(1.2, options.speed))
        if abs(speed - 1.0) > 0.001 {
            let newDuration = CMTimeMultiplyByFloat64(range.duration, multiplier: 1.0 / speed)
            composition.scaleTimeRange(
                CMTimeRange(start: .zero, duration: range.duration),
                toDuration: newDuration
            )
        }

        let transformed = videoTrack.naturalSize.applying(videoTrack.preferredTransform)
        let displaySize = CGSize(width: abs(transformed.width), height: abs(transformed.height))
        let outputSize = Self.outputSize(for: displaySize, options: options)

        PerturbCompositor.configure(options: options, outputSize: outputSize, transform: videoTrack.preferredTransform)

        // 3) 合成配置：自定义 compositor 负责扰动，系统负责音画交织与硬件编码
        let fps = max(15, min(options.fps, 60))
        let videoComposition = AVMutableVideoComposition()
        videoComposition.customVideoCompositorClass = PerturbCompositor.self
        videoComposition.renderSize = outputSize
        videoComposition.renderScale = 1.0
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: composition.duration)
        instruction.layerInstructions = [AVMutableVideoCompositionLayerInstruction(assetTrack: compVideo)]
        videoComposition.instructions = [instruction]

        // 4) 导出
        try? FileManager.default.removeItem(at: output)
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw RewriteError.writerFailed
        }
        exporter.videoComposition = videoComposition
        exporter.outputURL = output
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        exporter.metadata = [] as [AVMetadataItem]

        let progressTask = Task {
            while !Task.isCancelled {
                progress?(min(max(Double(exporter.progress), 0), 1) * 0.95)
                if exporter.status == .completed || exporter.status == .failed || exporter.status == .cancelled { break }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            exporter.exportAsynchronously {
                switch exporter.status {
                case .completed:
                    cont.resume()
                case .cancelled:
                    cont.resume(throwing: CancellationError())
                default:
                    cont.resume(throwing: RewriteError.encodingFailed(exporter.error?.localizedDescription ?? "导出失败"))
                }
            }
        }
        progressTask.cancel()
        progress?(1.0)
    }

    /// 输出尺寸：最长边封顶、宽高都取偶数（H.264 要求）
    private static func outputSize(for display: CGSize, options: ProcessingOptions) -> CGSize {
        var w = display.width
        var h = display.height

        if options.blurCanvas {
            // 模糊画布模式统一输出竖屏 1080×1920
            return CGSize(width: 1080, height: 1920)
        }

        let longest = max(w, h)
        if longest > options.maxDimension {
            let ratio = options.maxDimension / longest
            w *= ratio
            h *= ratio
        }
        return CGSize(width: floor(w / 2) * 2, height: floor(h / 2) * 2)
    }
}

/// 单帧渲染器：把一路扰动串成 CoreImage 滤镜链
final class FrameRenderer {
    private let options: ProcessingOptions
    private let outputSize: CGSize
    private let preferredTransform: CGAffineTransform
    private let context: CIContext
    private let canvas: CGRect

    init(options: ProcessingOptions,
         outputSize: CGSize,
         preferredTransform: CGAffineTransform,
         context: CIContext) {
        self.options = options
        self.outputSize = outputSize
        self.preferredTransform = preferredTransform
        self.context = context
        self.canvas = CGRect(origin: .zero, size: outputSize)
    }

    func render(_ source: CVPixelBuffer, into destination: CVPixelBuffer) {
        var image = CIImage(cvPixelBuffer: source)

        // 方向校正（iPhone 竖拍视频靠 preferredTransform 旋转）
        image = image.transformed(by: preferredTransform)
        image = image.transformed(by: CGAffineTransform(
            translationX: -image.extent.minX, y: -image.extent.minY
        ))

        var working = options.blurCanvas ? makeCanvas(image) : makeCropped(image)

        if options.mirror {
            working = working.oriented(.upMirrored)
            working = working.transformed(by: CGAffineTransform(
                translationX: -working.extent.minX, y: -working.extent.minY
            ))
        }

        working = working.applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: options.brightness,
            kCIInputContrastKey: options.contrast,
            kCIInputSaturationKey: options.saturation
        ])

        working = fillCanvas(working)

        if options.noise > 0.001 {
            working = addNoise(working)
        }

        context.render(working.cropped(to: canvas), to: destination)
    }

    /// 随机偏移裁剪 + 微旋转
    private func makeCropped(_ image: CIImage) -> CIImage {
        let extent = image.extent
        let scale = max(options.cropScale, 1.0)
        let cropW = extent.width / scale
        let cropH = extent.height / scale

        // 裁剪窗口在画面内随机平移：改变构图指纹，但不翻转文字
        let maxDX = max((extent.width - cropW) / 2, 0)
        let maxDY = max((extent.height - cropH) / 2, 0)
        let centerX = extent.midX + CGFloat(options.cropOffsetX) * maxDX
        let centerY = extent.midY + CGFloat(options.cropOffsetY) * maxDY

        var result = image.cropped(to: CGRect(
            x: centerX - cropW / 2,
            y: centerY - cropH / 2,
            width: cropW, height: cropH
        ))

        if abs(options.rotateDegrees) > 0.01 {
            let angle = CGFloat(options.rotateDegrees) * .pi / 180
            result = result.transformed(by: CGAffineTransform(rotationAngle: angle))
            // 再向内裁一圈，吃掉旋转带来的透明三角
            let e = result.extent
            let w = cropW * 0.9, h = cropH * 0.9
            result = result.cropped(to: CGRect(
                x: e.midX - w / 2, y: e.midY - h / 2, width: w, height: h
            ))
        }
        return result
    }

    /// 模糊画布：模糊放大的底 + 等比缩小的主体
    private func makeCanvas(_ image: CIImage) -> CIImage {
        let extent = image.extent

        let bgScale = max(outputSize.width / extent.width, outputSize.height / extent.height)
        let background = image
            .transformed(by: CGAffineTransform(scaleX: bgScale, y: bgScale))
            .cropped(to: canvas)
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 28])
            .cropped(to: canvas)
            .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.12])

        let fgScale = min(outputSize.width / extent.width, outputSize.height / extent.height) * 0.94
        let fgW = extent.width * fgScale
        let fgH = extent.height * fgScale
        let foreground = image
            .transformed(by: CGAffineTransform(scaleX: fgScale, y: fgScale))
            .transformed(by: CGAffineTransform(
                translationX: (outputSize.width - fgW) / 2,
                y: (outputSize.height - fgH) / 2
            ))

        return foreground.applyingFilter("CISourceOverCompositing", parameters: [
            kCIInputBackgroundImageKey: background
        ])
    }

    /// 等比放大并居中裁到输出画布
    private func fillCanvas(_ image: CIImage) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }

        let scale = max(canvas.width / extent.width, canvas.height / extent.height)
        var result = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

        let e = result.extent
        let crop = CGRect(
            x: e.midX - canvas.width / 2,
            y: e.midY - canvas.height / 2,
            width: canvas.width, height: canvas.height
        )
        result = result.cropped(to: crop).transformed(by: CGAffineTransform(
            translationX: -crop.minX, y: -crop.minY
        ))
        return result
    }

    /// 叠加低透明度噪点，打乱像素级指纹
    private func addNoise(_ image: CIImage) -> CIImage {
        guard let noiseFilter = CIFilter(name: "CIRandomGenerator"),
              let raw = noiseFilter.outputImage else { return image }

        let noise = raw
            .cropped(to: canvas)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: options.noise)
            ])

        return noise
            .applyingFilter("CISourceOverCompositing", parameters: [
                kCIInputBackgroundImageKey: image
            ])
            .cropped(to: canvas)
    }
}
