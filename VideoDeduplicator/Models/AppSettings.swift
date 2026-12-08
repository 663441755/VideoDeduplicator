import Foundation
import SwiftUI

/// 全局设置 — 环境对象注入
@MainActor
final class AppSettings: ObservableObject {

    // MARK: - 去重参数
    /// 相似度阈值（0-1），越高越严格。默认 0.60（搬运场景：二次压缩/加字幕仍能识别）
    @Published var similarityThreshold: Double = 0.60 {
        didSet { UserDefaults.standard.set(similarityThreshold, forKey: "threshold") }
    }

    /// 每段视频采样多少帧做哈希（5-30）
    @Published var framesPerVideo: Int = 10 {
        didSet { UserDefaults.standard.set(framesPerVideo, forKey: "framesPerVideo") }
    }

    /// 候选帧提取策略
    @Published var frameSamplingStrategy: FrameSampling = .uniform {
        didSet { UserDefaults.standard.set(frameSamplingStrategy.rawValue, forKey: "sampling") }
    }

    enum FrameSampling: String, CaseIterable, Identifiable {
        case uniform     // 均匀采样
        case keyframes   // 关键帧（I帧）
        case perceptual  // 感知采样（忽略静态片段）
        var id: String { rawValue }
    }

    // MARK: - 保留策略
    @Published var keepStrategy: KeepStrategy = .noWatermark {
        didSet { UserDefaults.standard.set(keepStrategy.rawValue, forKey: "keepStrategy") }
    }

    enum KeepStrategy: String, CaseIterable, Identifiable {
        case highestResolution    // 分辨率最高
        case longestDuration      // 时长最长
        case largestFile          // 文件最大
        case noWatermark          // 无水印优先（搬运场景推荐）
        case newest               // 最新时间
        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .highestResolution: return "分辨率最高"
            case .longestDuration:   return "时长最长"
            case .largestFile:       return "文件最大"
            case .noWatermark:       return "无水印优先"
            case .newest:            return "最新时间"
            }
        }
    }

    // MARK: - 搬运场景专用
    /// 扫描时自动识别海外平台水印
    @Published var autoDetectWatermark: Bool = true {
        didSet { UserDefaults.standard.set(autoDetectWatermark, forKey: "detectWM") }
    }

    /// 扫描完成后自动生成发布清单（CSV）
    @Published var autoGenerateManifest: Bool = false {
        didSet { UserDefaults.standard.set(autoGenerateManifest, forKey: "genManifest") }
    }

    /// 默认来源（用于记录搬运轨迹）
    @Published var defaultSourceTag: String = "mixed" {
        didSet { UserDefaults.standard.set(defaultSourceTag, forKey: "sourceTag") }
    }

    // MARK: - 初始化读取持久化
    init() {
        let ud = UserDefaults.standard
        if ud.object(forKey: "threshold") != nil {
            similarityThreshold = ud.double(forKey: "threshold")
        }
        if ud.object(forKey: "framesPerVideo") != nil {
            framesPerVideo = ud.integer(forKey: "framesPerVideo")
        }
        if let s = ud.string(forKey: "sampling"), let v = FrameSampling(rawValue: s) {
            frameSamplingStrategy = v
        }
        if let k = ud.string(forKey: "keepStrategy"), let v = KeepStrategy(rawValue: k) {
            keepStrategy = v
        }
        if ud.object(forKey: "detectWM") != nil {
            autoDetectWatermark = ud.bool(forKey: "detectWM")
        }
        if ud.object(forKey: "genManifest") != nil {
            autoGenerateManifest = ud.bool(forKey: "genManifest")
        }
        if let t = ud.string(forKey: "sourceTag") {
            defaultSourceTag = t
        }
    }

    /// 重置为搬运场景推荐参数
    func resetToRecommended() {
        similarityThreshold = 0.60
        framesPerVideo = 12
        frameSamplingStrategy = .perceptual
        keepStrategy = .noWatermark
        autoDetectWatermark = true
        autoGenerateManifest = false
    }
}
