import Foundation

/// 去重引擎 — 基于感知哈希 + Union-Find 分组
///
/// 执行流程：
/// 1. 两两比对视频级相似度
/// 2. 超过阈值的对合并进同一组
/// 3. 对每组应用智能保留策略，选出推荐保留项
///
/// 复杂度：O(N²)，通过 representativeHash 做 2 层筛剪枝
actor DeduplicationEngine {

    // MARK: - 对外入口

    /// 对一批已计算好哈希的视频做去重分组
    /// - Parameters:
    ///   - videos: 已完成哈希计算的 VideoItem 列表
    ///   - threshold: 相似度阈值（0-1）
    ///   - strategy: 智能保留策略
    ///   - progress: 进度回调 (已处理对数 / 总对数)
    /// - Returns: ScanSummary 结果
    func deduplicate(
        videos: [VideoItem],
        threshold: Double,
        strategy: AppSettings.KeepStrategy,
        progress: ((Int, Int) -> Void)? = nil
    ) async -> ScanSummary {
        var summary = ScanSummary()
        summary.totalScanned = videos.count

        guard videos.count >= 2 else {
            summary.uniqueVideos = videos
            return summary
        }

        let totalPairs = videos.count * (videos.count - 1) / 2

        // === Step 1: Union-Find 合并重复组 ===
        var uf = UnionFind(count: videos.count)
        var simCache: [Int: [Int: Double]] = [:]  // 两两相似度缓存

        var processed = 0
        for i in 0..<videos.count {
            for j in (i + 1)..<videos.count {
                let va = videos[i], vb = videos[j]

                // 剪枝：代表哈希粗筛（放宽阈值，避免把"裁剪/加黑边"的真重复误剪掉）
                let hamming = PerceptualHasher.hammingDistance(va.representativeHash, vb.representativeHash)
                let estimatedSim = 1.0 - Double(hamming) / 64.0
                if estimatedSim < max(threshold - 0.32, 0) {
                    processed += 1
                    progress?(processed, totalPairs)
                    continue
                }

                // 多信号融合相似度
                let sim = self.combinedSimilarity(va, vb)
                simCache[i, default: [:]][j] = sim

                if sim >= threshold {
                    uf.union(i, j)
                }

                processed += 1
                progress?(processed, totalPairs)
            }
        }

        // === Step 2: 从 Union-Find 提取分组 ===
        var groupMap: [Int: [Int]] = [:]
        for idx in 0..<videos.count {
            let root = uf.find(idx)
            groupMap[root, default: []].append(idx)
        }

        var duplicates: [DuplicateGroup] = []
        var unique: [VideoItem] = []

        for (_, indices) in groupMap {
            guard indices.count >= 2 else {
                unique.append(videos[indices[0]])
                continue
            }

            let groupVideos = indices.map { videos[$0] }

            // 计算组内平均相似度
            var totalSim: Double = 0
            var pairCount = 0
            var pairList: [(UUID, UUID, Double)] = []
            for a in 0..<indices.count {
                for b in (a + 1)..<indices.count {
                    let i = indices[a], j = indices[b]
                    let sim = simCache[i]?[j] ?? 0
                    totalSim += sim
                    pairCount += 1
                    pairList.append((videos[i].id, videos[j].id, sim))
                }
            }
            let avgSim = pairCount > 0 ? totalSim / Double(pairCount) : 0

            var group = DuplicateGroup(videos: groupVideos, similarityScore: avgSim)
            group.pairSimilarities = pairList.sorted { $0.2 > $1.2 }

            // === Step 3: 应用智能保留策略 ===
            group.recommendedKeepID = KeepPolicy.pickBest(in: groupVideos, strategy: strategy).id
            duplicates.append(group)
        }

        summary.duplicateGroups = duplicates.sorted { $0.count > $1.count }
        summary.uniqueVideos = unique
        return summary
    }

    // MARK: - 多信号融合

    /// 视觉相似度：pHash（结构） + Vision FeaturePrint（语义/抗几何变换）
    /// 顺序覆盖率：LIS 校验帧序一致性，抑制"乱序也匹配上"的虚高
    /// 音频指纹：音频高度一致时作为加成，抓"换画面同音频"的搬运
    private func combinedSimilarity(_ a: VideoItem, _ b: VideoItem) -> Double {
        let hashSim = PerceptualHasher.videoSimilarity(a.frameHashes, b.frameHashes)

        var visual = hashSim
        if let featureSim = bestFrameFeatureSimilarity(a.frameFeatures, b.frameFeatures) {
            visual = hashSim * 0.40 + featureSim * 0.60
        }

        let ordered = SequenceAligner.orderedCoverage(a.frameHashes, b.frameHashes)

        var score = visual * 0.78 + ordered * 0.22

        if let fa = a.audioFingerprint, let fb = b.audioFingerprint {
            let audioSim = AudioFingerprint.similarity(fa, fb)
            if audioSim >= 0.85 {
                score = min(1.0, score + 0.12)
            }
        }

        return max(0, min(1, score))
    }

    /// 逐帧找最佳匹配后取平均（允许帧序不一致）
    private func bestFrameFeatureSimilarity(_ a: [[Float]], _ b: [[Float]]) -> Double? {
        guard !a.isEmpty, !b.isEmpty else { return nil }
        guard let firstA = a.first, let firstB = b.first,
              !firstA.isEmpty, firstA.count == firstB.count else { return nil }

        var total = 0.0
        var count = 0
        for featureA in a {
            guard featureA.count == firstA.count else { continue }
            var best = 0.0
            for featureB in b {
                guard featureB.count == firstA.count else { continue }
                let sim = VisionFeatureExtractor.similarity(featureA, featureB)
                if sim > best { best = sim }
            }
            total += best
            count += 1
        }
        return count > 0 ? total / Double(count) : nil
    }

    // MARK: - Union-Find（并查集）内部类

    private final class UnionFind {
        var parent: [Int]
        var rank: [Int]

        init(count: Int) {
            parent = Array(0..<count)
            rank = [Int](repeating: 0, count: count)
        }

        func find(_ x: Int) -> Int {
            if parent[x] != x { parent[x] = find(parent[x]) }
            return parent[x]
        }

        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra == rb { return }
            if rank[ra] < rank[rb] {
                parent[ra] = rb
            } else if rank[ra] > rank[rb] {
                parent[rb] = ra
            } else {
                parent[rb] = ra
                rank[ra] += 1
            }
        }
    }
}

// MARK: - 智能保留策略

enum KeepPolicy {

    /// 根据策略选出最优保留项
    static func pickBest(in videos: [VideoItem], strategy: AppSettings.KeepStrategy) -> VideoItem {
        guard !videos.isEmpty else { fatalError("empty") }

        switch strategy {
        case .highestResolution:
            return videos.max { $0.resolution.width * $0.resolution.height < $1.resolution.width * $1.resolution.height } ?? videos[0]

        case .longestDuration:
            return videos.max { $0.duration < $1.duration } ?? videos[0]

        case .largestFile:
            return videos.max { $0.fileSize < $1.fileSize } ?? videos[0]

        case .noWatermark:
            // 优先无水印 → 其次文件最大
            let noWM = videos.filter { $0.watermarkStatus != .hasWatermark }
            if !noWM.isEmpty {
                return noWM.max { $0.fileSize < $1.fileSize } ?? noWM[0]
            }
            return videos.max { $0.fileSize < $1.fileSize } ?? videos[0]

        case .newest:
            return videos.max { $0.createdAt < $1.createdAt } ?? videos[0]
        }
    }
}
