import Foundation
import AVFoundation
import UIKit
import Photos
import VideoToolbox
import MetalKit

/// 视频帧采样策略
enum FrameSamplingStrategy {
    /// 均匀采样：按时间间隔取 N 帧（简单高效）
    case uniform(count: Int)
    /// 关键帧采样：只取 H.264 I 帧
    case keyframes(maxCount: Int)
    /// 感知采样：过滤掉内容相似的相邻帧，取有代表性的
    case perceptual(count: Int)
}

/// 单帧的多路签名
struct FrameSignature {
    var hash: UInt64        // 64bit DCT pHash
    var feature: [Float]    // Vision FeaturePrint（提取失败时为空数组）
}

/// 帧提取器 — 从 AVAsset 中抽取帧并计算 pHash / FeaturePrint
actor FrameExtractor {

    // MARK: - 主入口

    /// 从 PHAsset 计算帧签名
    func extractFromPHAsset(_ asset: PHAsset,
                            strategy: FrameSamplingStrategy,
                            progressHandler: ((Double) -> Void)? = nil) async throws -> [FrameSignature] {
        let reqOptions = PHVideoRequestOptions()
        reqOptions.isNetworkAccessAllowed = true
        reqOptions.deliveryMode = .fastFormat

        let avAsset: AVAsset = try await withCheckedThrowingContinuation { cont in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: reqOptions) { avAsset, _, _ in
                if let avAsset = avAsset {
                    cont.resume(returning: avAsset)
                } else {
                    cont.resume(throwing: FrameError.assetLoadFailed)
                }
            }
        }

        return try await extract(from: avAsset, strategy: strategy, progressHandler: progressHandler)
    }

    /// 从文件 URL 计算帧签名
    func extractFromFile(_ url: URL,
                         strategy: FrameSamplingStrategy,
                         progressHandler: ((Double) -> Void)? = nil) async throws -> [FrameSignature] {
        let asset = AVURLAsset(url: url)
        return try await extract(from: asset, strategy: strategy, progressHandler: progressHandler)
    }

    // MARK: - 内部实现

    private func extract(from asset: AVAsset,
                         strategy: FrameSamplingStrategy,
                         progressHandler: ((Double) -> Void)?) async throws -> [FrameSignature] {
        // 确认有视频轨道
        guard let track = asset.tracks(withMediaType: .video).first else {
            throw FrameError.noVideoTrack
        }

        let duration = CMTimeGetSeconds(asset.duration)
        guard duration > 0 else { throw FrameError.invalidDuration }

        // 根据策略决定采样时间点
        let sampleTimes = self.sampleTimes(for: strategy, duration: duration)

        // 用 AVAssetImageGenerator 抽帧（比 AVFoundation 逐帧解码轻量）
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = preferredSize(for: track, strategy: strategy)
        generator.requestedTimeToleranceAfter = .zero
        generator.requestedTimeToleranceBefore = .zero

        var signatures = [FrameSignature]()
        signatures.reserveCapacity(sampleTimes.count)

        var processed = 0
        let total = sampleTimes.count

        for time in sampleTimes {
            do {
                let frame = try await generator.image(at: time)

                // 关键一步：先裁掉黑边/字幕条，再算哈希与特征
                let prepared = ImagePreprocessor.cropBlackBars(frame.image)

                guard let hash = PerceptualHasher.hash(from: prepared) else {
                    processed += 1
                    progressHandler?(Double(processed) / Double(total))
                    continue
                }
                let feature = VisionFeatureExtractor.feature(from: prepared) ?? []
                signatures.append(FrameSignature(hash: hash, feature: feature))
            } catch {
                // 跳过抽帧失败的时间点（关键帧策略在非关键帧位置会失败）
                continue
            }
            processed += 1
            progressHandler?(Double(processed) / Double(total))
        }

        // 感知策略：再过滤一遍相似帧
        if case .perceptual = strategy {
            signatures = self.filterPerceptually(signatures, minSimilarity: 0.85)
        }

        return signatures
    }

    // MARK: - 采样时间计算

    private func sampleTimes(for strategy: FrameSamplingStrategy, duration: Double) -> [CMTime] {
        switch strategy {
        case .uniform(let count):
            // 在视频内部均匀分布（不包含首尾，避免开头黑屏）
            let step = duration / Double(count + 1)
            return (1...count).map { i in
                CMTime(seconds: Double(i) * step, preferredTimescale: 600)
            }

        case .keyframes(let maxCount):
            // 关键帧需要先从 track 读取
            return []  // 将在 extract 中单独处理

        case .perceptual(let count):
            // 先按 3x 密度均匀抽，再过滤
            let denseTimes = sampleTimes(for: .uniform(count: count * 3), duration: duration)
            return denseTimes
        }
    }

    private func preferredSize(for track: AVAssetTrack, strategy: FrameSamplingStrategy) -> CGSize {
        // pHash 只需 32×32，但解码时用较大尺寸可以提取更多细节
        // 对于搬运视频，取 256 宽度足够平衡速度和精度
        let targetWidth: CGFloat = 256
        let aspect = track.naturalSize.width / max(track.naturalSize.height, 1)
        let height = targetWidth / aspect
        return CGSize(width: targetWidth, height: max(height, 144))
    }

    /// 感知去重：去掉与前一帧过于相似的帧（同 0.85 以上的相似度 → 只保留第一帧）
    private func filterPerceptually(_ signatures: [FrameSignature], minSimilarity: Double) -> [FrameSignature] {
        guard !signatures.isEmpty else { return [] }

        var result = [FrameSignature]()
        for sig in signatures {
            if let last = result.last {
                let sim = PerceptualHasher.similarity(sig.hash, last.hash)
                if sim < minSimilarity {
                    result.append(sig)
                }
            } else {
                result.append(sig)
            }
        }
        return result
    }

    // MARK: - 错误

    enum FrameError: LocalizedError {
        case noVideoTrack
        case invalidDuration
        case assetLoadFailed

        var errorDescription: String? {
            switch self {
            case .noVideoTrack:     return "没有找到视频轨道"
            case .invalidDuration:  return "视频时长异常"
            case .assetLoadFailed:  return "视频加载失败"
            }
        }
    }
}
