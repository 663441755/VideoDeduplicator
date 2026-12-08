import Foundation
import SwiftUI
import Photos
import AVFoundation

/// 扫描状态
enum ScanStatus {
    case idle
    case requestingPermission
    case loadingAssets(current: Int, total: Int)
    case hashing(current: Int, total: Int, videoName: String)
    case deduplicating(pairsProcessed: Int, totalPairs: Int)
    case watermarkDetecting(current: Int, total: Int)
    case completed(ScanSummary)
    case failed(String)

    var isRunning: Bool {
        switch self {
        case .idle, .completed, .failed: return false
        default: return true
        }
    }

    var progressText: String {
        switch self {
        case .idle:                       return "等待开始"
        case .requestingPermission:        return "请求相册权限..."
        case .loadingAssets(let c, let t): return "加载视频 \(c)/\(t)"
        case .hashing(let c, let t, let n): return "计算哈希 \(c)/\(t) · \(n)"
        case .deduplicating(let p, let t): return "比对中 \(p)/\(t)"
        case .watermarkDetecting(let c, let t): return "检测水印 \(c)/\(t)"
        case .completed:                   return "完成"
        case .failed(let msg):             return "失败：\(msg)"
        }
    }

    var progress: Double {
        switch self {
        case .loadingAssets(let c, let t),
             .hashing(let c, let t, _),
             .watermarkDetecting(let c, let t):
            return t > 0 ? Double(c) / Double(t) : 0
        case .deduplicating(let p, let t):
            return t > 0 ? Double(p) / Double(t) : 0
        case .completed: return 1
        default: return 0
        }
    }
}

/// 视频扫描调度器 — SwiftUI 环境对象
@MainActor
final class VideoScanner: ObservableObject {

    @Published private(set) var status: ScanStatus = .idle
    @Published private(set) var currentVideos: [VideoItem] = []
    @Published private(set) var lastSummary: ScanSummary? = nil

    private let extractor = FrameExtractor()
    private let dedupEngine = DeduplicationEngine()
    private let watermarkDetector = WatermarkDetector()

    // MARK: - 主扫描流程（相册来源）

    /// 扫描相册中所有视频
    func scanAllFromLibrary(settings: AppSettings) async {
        // 1. 请求权限
        status = .requestingPermission
        let auth = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard auth == .authorized || auth == .limited else {
            status = .failed("相册权限被拒绝，请在设置中开启")
            return
        }

        // 2. 加载相册视频资产
        let fetchResult = PHAsset.fetchAssets(with: .video, options: nil)
        var assets: [PHAsset] = []
        fetchResult.enumerateObjects { asset, _, _ in assets.append(asset) }

        status = .loadingAssets(current: 0, total: assets.count)

        var videos: [VideoItem] = []
        videos.reserveCapacity(assets.count)

        for (idx, asset) in assets.enumerated() {
            let v = VideoItem(
                assetID: asset.localIdentifier,
                fileName: asset.localIdentifier,
                asset: asset,
                duration: asset.duration,
                resolution: CGSize(width: asset.pixelWidth, height: asset.pixelHeight),
                createdAt: asset.creationDate ?? Date()
            )
            videos.append(v)
            status = .loadingAssets(current: idx + 1, total: assets.count)
        }

        currentVideos = videos

        // 3. 哈希计算（并发批处理，限制并发数为 3 避免内存 OOM）
        let samplingStrategy = mapSampling(settings.frameSamplingStrategy, count: settings.framesPerVideo)
        await computeHashes(for: &videos, strategy: samplingStrategy, maxConcurrency: 3)

        // 4. 水印检测（可选）
        if settings.autoDetectWatermark {
            await detectWatermarks(for: &videos)
        }

        // 5. 去重引擎
        let summary = await dedupEngine.deduplicate(
            videos: videos,
            threshold: settings.similarityThreshold,
            strategy: settings.keepStrategy,
            progress: { [weak self] p, t in
                Task { @MainActor in self?.status = .deduplicating(pairsProcessed: p, totalPairs: t) }
            }
        )

        // 6. 自动生成发布清单（可选）
        if settings.autoGenerateManifest {
            StorageService.shared.exportManifest(summary: summary, sourceTag: settings.defaultSourceTag)
        }

        currentVideos = videos
        lastSummary = summary
        status = .completed(summary)
    }

    // MARK: - 文件 URL 来源（"文件"App 导入）

    func scanFromFiles(urls: [URL], settings: AppSettings) async {
        status = .loadingAssets(current: 0, total: urls.count)

        var videos: [VideoItem] = []
        videos.reserveCapacity(urls.count)

        for (idx, url) in urls.enumerated() {
            let asset = AVURLAsset(url: url)
            let duration = CMTimeGetSeconds(asset.duration)
            let track = asset.tracks(withMediaType: .video).first
            let resolution = track?.naturalSize ?? .zero

            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let createdAt = (attrs?[.creationDate] as? Date) ?? Date()

            let v = VideoItem(
                assetID: url.path,
                fileName: url.lastPathComponent,
                fileURL: url,
                duration: duration,
                resolution: resolution,
                fileSize: size,
                createdAt: createdAt
            )
            videos.append(v)
            status = .loadingAssets(current: idx + 1, total: urls.count)
        }

        currentVideos = videos

        let samplingStrategy = mapSampling(settings.frameSamplingStrategy, count: settings.framesPerVideo)
        await computeHashes(for: &videos, strategy: samplingStrategy, maxConcurrency: 3)

        if settings.autoDetectWatermark {
            await detectWatermarks(for: &videos)
        }

        let summary = await dedupEngine.deduplicate(
            videos: videos,
            threshold: settings.similarityThreshold,
            strategy: settings.keepStrategy,
            progress: { [weak self] p, t in
                Task { @MainActor in self?.status = .deduplicating(pairsProcessed: p, totalPairs: t) }
            }
        )

        currentVideos = videos
        lastSummary = summary
        status = .completed(summary)
    }

    // MARK: - 辅助方法

    private func mapSampling(_ s: AppSettings.FrameSampling, count: Int) -> FrameSamplingStrategy {
        switch s {
        case .uniform:    return .uniform(count: count)
        case .keyframes:  return .keyframes(maxCount: count)
        case .perceptual: return .perceptual(count: count)
        }
    }

    /// 限制并发的批处理哈希
    private func computeHashes(for videos: inout [VideoItem], strategy: FrameSamplingStrategy, maxConcurrency: Int) async {
        var activeTasks: [Int: Task<Void, Never>] = [:]
        let semaphore = AsyncThrowingSemaphore(value: maxConcurrency)

        for (idx, video) in videos.enumerated() {
            await semaphore.wait()

            let task = Task { [weak self] in
                defer { Task { try? await semaphore.signal() } }
                guard let self = self else { return }

                Task { @MainActor in
                    self.status = .hashing(current: idx + 1, total: videos.count, videoName: video.fileName)
                    videos[idx].processingStatus = .hashing
                }

                do {
                    let hashes: [UInt64]
                    if let phAsset = video.asset {
                        hashes = try await self.extractor.extractFromPHAsset(phAsset, strategy: strategy)
                    } else if let url = video.fileURL {
                        hashes = try await self.extractor.extractFromFile(url, strategy: strategy)
                    } else {
                        return
                    }

                    Task { @MainActor in
                        videos[idx].frameHashes = hashes
                        videos[idx].representativeHash = hashes.first ?? 0
                        videos[idx].processingStatus = .hashed
                    }
                } catch {
                    Task { @MainActor in
                        videos[idx].processingStatus = .error
                    }
                }
            }
            activeTasks[idx] = task
        }

        // 等待所有任务完成
        for (_, task) in activeTasks {
            await task.value
        }
    }

    private func detectWatermarks(for videos: inout [VideoItem]) async {
        for (idx, video) in videos.enumerated() {
            status = .watermarkDetecting(current: idx + 1, total: videos.count)
            do {
                let asset = try await loadAVAsset(for: video)
                let (status, platform) = await watermarkDetector.detect(video: video, asset: asset)
                videos[idx].watermarkStatus = status
                videos[idx].sourcePlatform = platform
            } catch {
                continue
            }
        }
    }

    private func loadAVAsset(for video: VideoItem) async throws -> AVAsset {
        if let url = video.fileURL { return AVURLAsset(url: url) }
        if let phAsset = video.asset {
            return try await withCheckedThrowingContinuation { cont in
                let opts = PHVideoRequestOptions()
                opts.isNetworkAccessAllowed = true
                PHImageManager.default().requestAVAsset(forVideo: phAsset, options: opts) { asset, _, err in
                    if let asset = asset { cont.resume(returning: asset) }
                    else { cont.resume(throwing: err ?? NSError(domain: "load", code: 1)) }
                }
            }
        }
        throw NSError(domain: "VideoScanner", code: -1)
    }

    // MARK: - 去重结果应用

    /// 根据组内推荐决定，批量标记"删除"
    func autoMarkDeletions(in summary: inout ScanSummary) {
        for idx in summary.duplicateGroups.indices {
            var group = summary.duplicateGroups[idx]
            guard let keepID = group.recommendedKeepID else { continue }
            for i in group.videos.indices {
                group.videos[i].keepDecision = group.videos[i].id == keepID ? .keep : .remove
            }
            summary.duplicateGroups[idx] = group
        }
    }

    /// 执行实际删除（相册中的视频）
    func performDeletions(in summary: ScanSummary) async throws -> Int {
        var deletedCount = 0
        let toRemove = summary.duplicateGroups.flatMap { $0.videos.filter { $0.keepDecision == .remove } }

        if toRemove.isEmpty { return 0 }

        try await PHPhotoLibrary.shared().performChanges {
            for item in toRemove {
                if let asset = item.asset {
                    PHAssetChangeRequest.deleteAssets([asset] as NSArray)
                    deletedCount += 1
                }
            }
        }
        return deletedCount
    }

    /// 重置
    func reset() {
        status = .idle
        currentVideos = []
        lastSummary = nil
    }
}

// MARK: - 简易异步信号量

actor AsyncThrowingSemaphore {
    private var value: Int
    private var waiters: [CheckedContinuation<Void, Error>] = []

    init(value: Int) { self.value = value }

    func wait() async throws {
        if value > 0 {
            value -= 1
        } else {
            try await withCheckedThrowingContinuation { cont in
                waiters.append(cont)
            }
        }
    }

    func signal() {
        if let w = waiters.first {
            waiters.removeFirst()
            w.resume()
        } else {
            value += 1
        }
    }
}
