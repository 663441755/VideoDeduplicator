import Foundation

/// 单个素材的处理任务
struct ProcessingJob: Identifiable {
    let id = UUID()
    let inputURL: URL
    var outputURL: URL?
    var progress: Double = 0
    var status: Status = .pending
    /// 处理后与原片的指纹相似度（0-1，越低说明指纹改得越彻底）
    var fingerprintSimilarity: Double?
    var errorMessage: String?

    enum Status {
        case pending, running, done, failed
    }

    var fileName: String { inputURL.lastPathComponent }

    var statusText: String {
        switch status {
        case .pending: return "待处理"
        case .running: return "处理中 \(Int(progress * 100))%"
        case .done:
            if let s = fingerprintSimilarity {
                return "完成 · 指纹相似度 \(Int(s * 100))%"
            }
            return "完成"
        case .failed: return errorMessage ?? "失败"
        }
    }
}
