import Foundation
import CoreGraphics

/// 去重强度预设
enum DedupPreset: String, CaseIterable, Identifiable {
    case light, standard, deep
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .light:    return "轻度"
        case .standard: return "标准"
        case .deep:     return "深度"
        }
    }

    var subtitle: String {
        switch self {
        case .light:    return "改动小 · 画质最好"
        case .standard: return "裁剪+噪点+变速 · 不翻字"
        case .deep:     return "全维度扰动 · 差异最大"
        }
    }
}

/// 一路指纹扰动参数
struct ProcessingOptions {
    // 画面
    var mirror: Bool = false         // 水平镜像（默认关：会把字幕/水印文字翻反）
    var cropScale: Double = 1.08     // 裁剪倍率（>1 表示裁掉边缘）
    var cropOffsetX: Double = 0      // 裁剪窗口水平偏移（-1~1，随机构图）
    var cropOffsetY: Double = 0      // 裁剪窗口垂直偏移
    var rotateDegrees: Double = 0.0  // 微旋转
    var brightness: Double = 0.02
    var contrast: Double = 1.04
    var saturation: Double = 1.06
    var noise: Double = 0.025        // 噪点透明度
    var blurCanvas: Bool = false     // 模糊画布（横屏素材转竖屏）

    // 音频 / 时序
    var speed: Double = 1.04         // 整体变速，音画时序同时改变
    var trimHead: Double = 0.25      // 去头（秒）
    var trimTail: Double = 0.25      // 去尾（秒）

    // 封装
    var bitrateMbps: Double = 6.0
    var fps: Int = 30
    var maxDimension: Double = 1920  // 输出最长边上限

    static func options(for preset: DedupPreset) -> ProcessingOptions {
        var o = ProcessingOptions()
        switch preset {
        case .light:
            o.mirror = false
            o.cropScale = 1.02
            o.brightness = 0.008
            o.contrast = 1.015
            o.saturation = 1.02
            o.noise = 0.0
            o.speed = 1.01
            o.trimHead = 0.1
            o.trimTail = 0.1
            o.bitrateMbps = 8.0
        case .standard:
            break // 默认值即标准
        case .deep:
            o.cropScale = 1.12
            o.rotateDegrees = 0.8
            o.brightness = 0.035
            o.contrast = 1.08
            o.saturation = 1.12
            o.noise = 0.04
            o.speed = 1.07
            o.trimHead = 0.5
            o.trimTail = 0.5
            o.bitrateMbps = 5.0
            o.fps = 25
        }
        return o
    }

    /// 每个视频加不同随机抖动，保证同一批素材的输出互不雷同
    func randomized() -> ProcessingOptions {
        var o = self
        o.cropScale += Double.random(in: -0.008...0.02)
        o.cropOffsetX = Double.random(in: -0.7...0.7)
        o.cropOffsetY = Double.random(in: -0.7...0.7)
        o.rotateDegrees += Double.random(in: -0.3...0.3)
        o.brightness += Double.random(in: -0.008...0.008)
        o.contrast += Double.random(in: -0.01...0.01)
        o.saturation += Double.random(in: -0.02...0.02)
        o.speed += Double.random(in: -0.012...0.012)
        o.bitrateMbps += Double.random(in: -0.6...0.6)
        return o
    }
}
