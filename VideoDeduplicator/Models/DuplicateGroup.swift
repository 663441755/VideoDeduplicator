import Foundation

/// 一组互相重复的视频
struct DuplicateGroup: Identifiable {
    let id: UUID
    var videos: [VideoItem]
    var similarityScore: Double  // 整体相似度 0-1

    /// 智能推荐保留哪一个（由 KeepStrategy 判定）
    var recommendedKeepID: UUID?

    /// 对比时两两之间的相似度明细
    var pairSimilarities: [(UUID, UUID, Double)] = []

    init(id: UUID = UUID(), videos: [VideoItem], similarityScore: Double = 0) {
        self.id = id
        self.videos = videos
        self.similarityScore = similarityScore
    }

    // MARK: - 便捷属性
    var count: Int { videos.count }

    /// 预估可释放空间（去掉推荐保留的那个之后）
    var estimatedSavings: Int64 {
        guard let keepID = recommendedKeepID,
              let keepItem = videos.first(where: { $0.id == keepID }) else {
            return videos.dropFirst().map { $0.fileSize }.reduce(0, +)
        }
        let total = videos.map { $0.fileSize }.reduce(0, +)
        return max(0, total - keepItem.fileSize)
    }

    var estimatedSavingsText: String {
        ByteCountFormatter.string(fromByteCount: estimatedSavings, countStyle: .file)
    }
}

/// 去重扫描结果汇总
struct ScanSummary {
    var totalScanned: Int = 0
    var duplicateGroups: [DuplicateGroup] = []
    var uniqueVideos: [VideoItem] = []

    var duplicateCount: Int {
        duplicateGroups.reduce(0) { $0 + $1.count }
    }

    var estimatedSavings: Int64 {
        duplicateGroups.map { $0.estimatedSavings }.reduce(0, +)
    }

    var estimatedSavingsText: String {
        ByteCountFormatter.string(fromByteCount: estimatedSavings, countStyle: .file)
    }

    /// 去重率 = 重复视频数 / 总数
    var deduplicationRate: Double {
        guard totalScanned > 0 else { return 0 }
        return Double(duplicateCount - duplicateGroups.count) / Double(totalScanned)
        // 组内保留1个，其余都是冗余
    }
}
