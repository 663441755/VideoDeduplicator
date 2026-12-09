import AVFoundation
import CoreImage
import CoreVideo

/// CoreImage 扰动合成器：由 AVAssetExportSession 驱动，系统负责音画交织与硬件编码
final class PerturbCompositor: NSObject, AVVideoCompositing {

    // 系统以无参构造创建，因此用静态配置传递参数（任务串行执行）
    private static var options = ProcessingOptions()
    private static var outputSize = CGSize(width: 1080, height: 1920)
    private static var transform = CGAffineTransform.identity

    static func configure(options: ProcessingOptions, outputSize: CGSize, transform: CGAffineTransform) {
        self.options = options
        self.outputSize = outputSize
        self.transform = transform
    }

    private var renderer: FrameRenderer?

    var sourcePixelBufferAttributes: [String: Any]? {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: Any] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        autoreleasepool {
            if renderer == nil {
                renderer = FrameRenderer(
                    options: Self.options,
                    outputSize: Self.outputSize,
                    preferredTransform: Self.transform,
                    context: CIContext(options: [.cacheIntermediates: false])
                )
            }

            let ids = request.videoCompositionInstruction.requiredSourceTrackIDs
            guard let trackID = (ids.first as? NSNumber)?.int32Value,
                  let source = request.sourceFrame(byTrackID: trackID) else {
                request.finishCancelledRequest()
                return
            }
            guard let dst = request.renderContext.newPixelBuffer(), let renderer else {
                request.finish(with: RewriteError.poolUnavailable)
                return
            }
            renderer.render(source, into: dst)
            request.finish(withComposedVideoFrame: dst)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}
}
