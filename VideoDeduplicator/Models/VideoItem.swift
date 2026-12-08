import Foundation
import AVFoundation
import Photos

/// 搬运视频条目 — 完整元数据 + 状态
struct VideoItem: Identifiable {
    let id: UUID
    let assetID: String            // PHAsset.localIdentifier 或文件路径
    var fileName: String
    var fileURL: URL?              // 文件路径（文件导入时）
    var asset: PHAsset?            // 相册资产（相册来源时）

    // ===== 视频元数据 =====
    var duration: TimeInterval     // 时长（秒）
    var resolution: CGSize          // 分辨率
    var fileSize: Int64            // 文件大小（字节）
    var bitrate: Double            // 估算码率（kbps）
    var createdAt: Date            // 创建时间
    var sourcePlatform: SourcePlatform? // 识别到的源平台水印

    // ===== 感知哈希 =====
    var frameHashes: [UInt64]      // 采样帧的 pHash（每帧 64 bit）
    var representativeHash: UInt64 // 最具代表性帧的 pHash（用于快速粗筛）
    var frameFeatures: [[Float]] = []   // 与 frameHashes 一一对应的 Vision FeaturePrint 向量
    var audioFingerprint: AudioFingerprint? = nil  // 音频指纹（无音轨时为 nil）

    // ===== 搬运状态 =====
    var watermarkStatus: WatermarkStatus = .undetected
    var processingStatus: ProcessingStatus = .pending
    var keepDecision: KeepDecision = .undecided

    enum SourcePlatform: String, CaseIterable {
        case youtube, tiktok, xtwitter, instagram, facebook, reddit, unknown
    }

    enum WatermarkStatus: String, Codable, CaseIterable {
        case undetected     // 未检测
        case hasWatermark   // 检测到水印
        case cleaned        // 已清洗水印
        case none           // 无水印
    }

    enum ProcessingStatus: String, Codable, CaseIterable {
        case pending        // 待处理
        case hashing        // 正在计算哈希
        case hashed         // 哈希完成
        case error          // 出错
    }

    enum KeepDecision: String, Codable, CaseIterable {
        case undecided      // 未决定
        case keep           // 保留
        case remove         // 删除
    }

    // MARK: - 便捷计算
    var durationText: String {
        let m = Int(duration) / 60
        let s = Int(duration) % 60
        return m > 0 ? String(format: "%dm%02ds", m, s) : String(format: "%ds", s)
    }

    var resolutionText: String {
        "\(Int(resolution.width))×\(Int(resolution.height))"
    }

    var fileSizeText: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    var isHorizontal: Bool {
        resolution.width > resolution.height
    }

    /// 简单 DCT 哈希的平均帧 — 用于快速相似度判断
    var hashHex: String {
        String(representativeHash, radix: 16).uppercased()
    }

    init(id: UUID = UUID(),
         assetID: String,
         fileName: String,
         fileURL: URL? = nil,
         asset: PHAsset? = nil,
         duration: TimeInterval = 0,
         resolution: CGSize = .zero,
         fileSize: Int64 = 0,
         bitrate: Double = 0,
         createdAt: Date = Date(),
         sourcePlatform: SourcePlatform? = nil,
         frameHashes: [UInt64] = [],
         representativeHash: UInt64 = 0) {
        self.id = id
        self.assetID = assetID
        self.fileName = fileName
        self.fileURL = fileURL
        self.asset = asset
        self.duration = duration
        self.resolution = resolution
        self.fileSize = fileSize
        self.bitrate = bitrate
        self.createdAt = createdAt
        self.sourcePlatform = sourcePlatform
        self.frameHashes = frameHashes
        self.representativeHash = representativeHash
    }
}
