import Foundation

/// 指纹自检：比对处理前后的感知哈希相似度
/// 复用 PerceptualHasher —— 数值越低，说明输出的指纹偏离原片越远
enum FingerprintSelfCheck {

    static func similarity(original: URL, processed: URL) async -> Double? {
        let extractor = FrameExtractor()
        let strategy = FrameSamplingStrategy.uniform(count: 6)

        guard let before = try? await extractor.extractFromFile(original, strategy: strategy),
              let after = try? await extractor.extractFromFile(processed, strategy: strategy),
              !before.isEmpty, !after.isEmpty else {
            return nil
        }

        return PerceptualHasher.videoSimilarity(
            before.map { $0.hash },
            after.map { $0.hash }
        )
    }
}
