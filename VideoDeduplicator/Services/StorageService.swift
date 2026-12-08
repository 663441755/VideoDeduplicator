import Foundation

/// 存储服务 — 发布清单导出 + 哈希缓存持久化
final class StorageService {
    static let shared = StorageService()

    private init() {}

    // MARK: - 目录

    /// 应用 Documents 目录下的 manifest 文件夹
    var manifestDirectory: URL {
        let fm = FileManager.default
        let doc = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = doc.appendingPathComponent("VideoDeduplicator/Manifests", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    // MARK: - CSV 发布清单导出

    /// 导出去重后的发布清单（搬运到国内平台前可以参考）
    /// 内容包含：保留/删除状态、来源、水印、时长、分辨率等关键字段
    @discardableResult
    func exportManifest(summary: ScanSummary, sourceTag: String) -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let filename = "manifest_\(formatter.string(from: Date()))_\(sourceTag).csv"
        let fileURL = manifestDirectory.appendingPathComponent(filename)

        var lines: [String] = []

        // CSV 表头
        lines.append([
            "video_id", "file_name", "decision", "source_platform",
            "watermark", "duration_sec", "resolution", "file_size_mb",
            "is_duplicate", "dup_group_size", "similarity_score", "keep_reason"
        ].joined(separator: ","))

        // 唯一视频
        for v in summary.uniqueVideos {
            lines.append(csvRow(v, decision: "keep", isDup: false, groupSize: 1, sim: 1.0))
        }

        // 重复组
        for group in summary.duplicateGroups {
            for v in group.videos {
                let decision: String
                let reason: String
                if v.id == group.recommendedKeepID {
                    decision = "keep"
                    reason = "recommended"
                } else {
                    decision = "remove"
                    reason = "duplicate_of_group"
                }
                lines.append(csvRow(v, decision: decision, isDup: true,
                                    groupSize: group.count, sim: group.similarityScore, keepReason: reason))
            }
        }

        let content = lines.joined(separator: "\n")
        do {
            try content.write(to: fileURL, atomically: true, encoding: .utf8)
            return fileURL
        } catch {
            print("❌ Manifest 导出失败: \(error)")
            return nil
        }
    }

    // MARK: - JSON 完整结果导出

    func exportJSON(summary: ScanSummary, sourceTag: String) -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let filename = "scan_\(formatter.string(from: Date()))_\(sourceTag).json"
        let fileURL = manifestDirectory.appendingPathComponent(filename)

        let export = ScanExport(
            timestamp: ISO8601DateFormatter().string(from: Date()),
            sourceTag: sourceTag,
            totalScanned: summary.totalScanned,
            duplicateGroupCount: summary.duplicateGroups.count,
            duplicateCount: summary.duplicateCount,
            estimatedSavingsBytes: summary.estimatedSavings,
            deduplicationRate: summary.deduplicationRate,
            groups: summary.duplicateGroups.map { group in
                GroupExport(
                    id: group.id.uuidString,
                    similarity: group.similarityScore,
                    recommendedKeepID: group.recommendedKeepID?.uuidString,
                    videos: group.videos.map { videoJSON($0) }
                )
            },
            uniqueVideos: summary.uniqueVideos.map { videoJSON($0) }
        )

        do {
            let data = try JSONEncoder().encode(export)
            try data.write(to: fileURL)
            return fileURL
        } catch {
            print("❌ JSON 导出失败: \(error)")
            return nil
        }
    }

    // MARK: - 哈希缓存（避免重复计算）

    private let hashCacheKey = "video_hash_cache_v1"
    private var hashCache: [String: [UInt64]] {
        get {
            guard let data = UserDefaults.standard.data(forKey: hashCacheKey),
                  let dict = try? JSONDecoder().decode([String: [UInt64]].self, from: data) else {
                return [:]
            }
            return dict
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: hashCacheKey)
            }
        }
    }

    func cachedHashes(for assetID: String) -> [UInt64]? {
        hashCache[assetID]
    }

    func cacheHashes(_ hashes: [UInt64], for assetID: String) {
        hashCache[assetID] = hashes
    }

    func clearHashCache() {
        UserDefaults.standard.removeObject(forKey: hashCacheKey)
    }

    // MARK: - 清理

    func deleteAllManifests() {
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: manifestDirectory, includingPropertiesForKeys: nil) {
            for file in files {
                try? fm.removeItem(at: file)
            }
        }
    }

    func listManifests() -> [URL] {
        let fm = FileManager.default
        return (try? fm.contentsOfDirectory(at: manifestDirectory, includingPropertiesForKeys: nil)) ?? []
    }

    // MARK: - CSV 辅助

    private func csvRow(_ v: VideoItem, decision: String, isDup: Bool,
                        groupSize: Int, sim: Double, keepReason: String = "") -> String {
        var fields: [String] = []
        fields.append(v.id.uuidString)
        fields.append(escape(v.fileName))
        fields.append(decision)
        fields.append(v.sourcePlatform?.rawValue ?? "")
        fields.append(v.watermarkStatus.rawValue)
        fields.append(String(format: "%.1f", v.duration))
        fields.append("\(Int(v.resolution.width))x\(Int(v.resolution.height))")
        fields.append(String(format: "%.2f", Double(v.fileSize) / 1_048_576))
        fields.append(isDup ? "yes" : "no")
        fields.append(String(groupSize))
        fields.append(String(format: "%.3f", sim))
        fields.append(keepReason)
        return fields.joined(separator: ",")
    }

    private func escape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    private func videoJSON(_ v: VideoItem) -> [String: Any] {
        [
            "id": v.id.uuidString,
            "fileName": v.fileName,
            "duration": v.duration,
            "resolution": "\(Int(v.resolution.width))x\(Int(v.resolution.height))",
            "fileSize": v.fileSize,
            "sourcePlatform": v.sourcePlatform?.rawValue ?? "",
            "watermark": v.watermarkStatus.rawValue,
            "keepDecision": v.keepDecision.rawValue,
            "createdAt": ISO8601DateFormatter().string(from: v.createdAt)
        ]
    }
}

// MARK: - 导出模型

struct ScanExport: Codable {
    let timestamp: String
    let sourceTag: String
    let totalScanned: Int
    let duplicateGroupCount: Int
    let duplicateCount: Int
    let estimatedSavingsBytes: Int64
    let deduplicationRate: Double
    let groups: [GroupExport]
    let uniqueVideos: [[String: AnyCodable]]
}

struct GroupExport: Codable {
    let id: String
    let similarity: Double
    let recommendedKeepID: String?
    let videos: [[String: AnyCodable]]
}

/// 简易 AnyCodable（避免引入第三方库）
struct AnyCodable: Codable {
    let value: Any

    init(_ value: Any) { self.value = value }

    init(from decoder: Decoder) throws {
        if let v = try? decoder.singleValueContainer().decode(String.self) { value = v }
        else if let v = try? decoder.singleValueContainer().decode(Double.self) { value = v }
        else if let v = try? decoder.singleValueContainer().decode(Int.self) { value = v }
        else if let v = try? decoder.singleValueContainer().decode(Bool.self) { value = v }
        else { value = "" }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        if let v = value as? String { try c.encode(v) }
        else if let v = value as? Double { try c.encode(v) }
        else if let v = value as? Int { try c.encode(v) }
        else if let v = value as? Bool { try c.encode(v) }
        else { try c.encode(String(describing: value)) }
    }
}
