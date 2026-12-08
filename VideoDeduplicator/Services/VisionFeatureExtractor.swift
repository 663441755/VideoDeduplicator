import Foundation
import CoreGraphics
import Vision

/// 苹果 Vision 感知特征向量（FeaturePrint）
///
/// 相比 64bit pHash，FeaturePrint 对以下变化鲁棒得多：
/// 裁剪、缩放、镜像、轻微旋转、加滤镜/调色、叠加水印。
/// 全部在本机完成，无网络、无第三方依赖、无许可风险。
enum VisionFeatureExtractor {

    /// 提取单帧的 FeaturePrint 向量（失败返回 nil）
    static func feature(from image: CGImage) -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .scaleFill

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        guard let observation = request.results?.first else { return nil }
        let count = observation.elementCount
        guard count > 0 else { return nil }

        var vector = [Float](repeating: 0, count: count)
        observation.data.withUnsafeBytes { src in
            guard let srcBase = src.baseAddress else { return }
            vector.withUnsafeMutableBytes { dst in
                guard let dstBase = dst.baseAddress else { return }
                let bytes = min(src.count, dst.count)
                if bytes > 0 {
                    memcpy(dstBase, srcBase, bytes)
                }
            }
        }
        return vector
    }

    /// 两个特征向量的相似度（0-1，1 表示几乎完全相同）
    /// Vision 的 computeDistance 用的是欧氏距离，这里用同样度量再映射到 0-1
    static func similarity(_ a: [Float], _ b: [Float]) -> Double {
        guard !a.isEmpty, a.count == b.count else { return 0 }
        var sum: Double = 0
        for i in 0..<a.count {
            let d = Double(a[i] - b[i])
            sum += d * d
        }
        let distance = sqrt(sum)
        let sim = 1.0 - distance
        return max(0, min(1, sim))
    }
}
