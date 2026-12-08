import Foundation

/// 帧序列对齐 — 用最长递增子序列（LIS）衡量「顺序一致性」
///
/// 解决的问题：搬运版本常常插片头、去片尾、加中插，
/// 导致两段视频的帧在时间轴上整体错位。
/// 单纯按"每帧找最相似帧"会虚高（乱序也能匹配上），
/// 加入顺序约束后，只有真正按顺序对上的帧才计入覆盖。
enum SequenceAligner {

    /// 有序覆盖率（0-1）
    /// - 对 A 的每帧在 B 中找最相似帧
    /// - 相似度达标的配对按 A 的顺序提取 B 的下标
    /// - 取最长递增子序列长度 / min(帧数)
    static func orderedCoverage(_ a: [UInt64],
                                _ b: [UInt64],
                                frameThreshold: Double = 0.70) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }

        var matchedIndices = [Int]()
        matchedIndices.reserveCapacity(a.count)

        for hashA in a {
            var bestIndex = -1
            var bestSim = 0.0
            for (j, hashB) in b.enumerated() {
                let sim = PerceptualHasher.similarity(hashA, hashB)
                if sim > bestSim {
                    bestSim = sim
                    bestIndex = j
                }
            }
            if bestSim >= frameThreshold, bestIndex >= 0 {
                matchedIndices.append(bestIndex)
            }
        }

        guard !matchedIndices.isEmpty else { return 0 }
        let lis = longestIncreasingSubsequenceLength(matchedIndices)
        let denominator = min(a.count, b.count)
        guard denominator > 0 else { return 0 }
        return Double(lis) / Double(denominator)
    }

    /// 耐心排序法求 LIS 长度，O(n log n)
    private static func longestIncreasingSubsequenceLength(_ values: [Int]) -> Int {
        var tails = [Int]()
        tails.reserveCapacity(values.count)

        for value in values {
            var low = 0
            var high = tails.count
            while low < high {
                let mid = (low + high) / 2
                if tails[mid] < value {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            if low == tails.count {
                tails.append(value)
            } else {
                tails[low] = value
            }
        }
        return tails.count
    }
}
