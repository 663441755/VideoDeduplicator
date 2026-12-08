import Foundation
import AVFoundation
import UIKit
import CoreGraphics

/// 简易水印检测 + 海外平台识别
///
/// 搬运场景专用：
/// 1. 用启发式方法检测水印（四角/边缘区域是否存在高对比度稳定图案）
/// 2. 识别常见海外平台的特征（主要是水印文字区域的颜色/位置模式）
///
/// 注意：这是启发式检测，不是 ML 模型。快速且对水印"存在/不存在"判断有效，
/// 但精确平台识别率有限。如果需要更高精度，可以替换为 CoreML 模型。
actor WatermarkDetector {

    // MARK: - 对外入口

    /// 从已抽好的帧哈希同时检测水印 + 识别源平台
    func detect(video: VideoItem, asset: AVAsset) async -> (VideoItem.WatermarkStatus, VideoItem.SourcePlatform?) {
        // 抽前 3 秒的若干帧做检测（水印一般会稳定出现在开头）
        let sampleTimes: [CMTime] = [
            CMTime(seconds: 0.5, preferredTimescale: 600),
            CMTime(seconds: 1.5, preferredTimescale: 600),
            CMTime(seconds: 2.5, preferredTimescale: 600),
        ]

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        var watermarkCount = 0
        var platformVotes: [VideoItem.SourcePlatform: Int] = [:]

        for time in sampleTimes {
            do {
                let frame = try await generator.image(at: time)
                let (hasWM, platform) = analyzeFrame(frame.image, resolution: video.resolution)
                if hasWM { watermarkCount += 1 }
                if let p = platform {
                    platformVotes[p, default: 0] += 1
                }
            } catch { continue }
        }

        // 至少 2/3 的帧检测到水印才算有
        let status: VideoItem.WatermarkStatus = watermarkCount >= 2 ? .hasWatermark : .none
        let platform = platformVotes.max { $0.value < $1.value }?.key
        return (status, platform)
    }

    // MARK: - 内部：帧分析

    /// 对单帧图像做水印检测 + 平台识别
    /// 策略：检测四角区域的高对比度小区域（水印通常出现在角落）
    private func analyzeFrame(_ image: CGImage, resolution: CGSize) -> (Bool, VideoItem.SourcePlatform?) {
        let w = image.width, h = image.height
        guard w > 100, h > 100 else { return (false, nil) }

        // 4 个角落各取 15% 区域
        let cornerRatio: CGFloat = 0.15
        let corners: [CGRect] = [
            CGRect(x: 0, y: 0, width: CGFloat(w) * cornerRatio, height: CGFloat(h) * cornerRatio),  // TL
            CGRect(x: CGFloat(w) * (1 - cornerRatio), y: 0, width: CGFloat(w) * cornerRatio, height: CGFloat(h) * cornerRatio), // TR
            CGRect(x: 0, y: CGFloat(h) * (1 - cornerRatio), width: CGFloat(w) * cornerRatio, height: CGFloat(h) * cornerRatio), // BL
            CGRect(x: CGFloat(w) * (1 - cornerRatio), y: CGFloat(h) * (1 - cornerRatio), width: CGFloat(w) * cornerRatio, height: CGFloat(h) * cornerRatio), // BR
        ]

        var cornerHasHighContrast = false
        for rect in corners {
            let subImage = image.cropping(to: rect)
            let contrast = computeLocalContrast(subImage ?? image)
            if contrast > 0.35 {
                cornerHasHighContrast = true
                break
            }
        }

        // 平台识别：基于角落亮度 + 对比度的启发式
        let platform = guessPlatform(from: image, corners: corners)

        return (cornerHasHighContrast, platform)
    }

    /// 计算局部对比度（标准差）
    private func computeLocalContrast(_ image: CGImage) -> Double {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h)
        let cs = CGColorSpaceCreateDeviceGray()
        if let ctx = CGContext(data: &pixels, width: w, height: h,
                               bitsPerComponent: 8, bytesPerRow: w,
                               space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue) {
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }

        let mean = pixels.map { Double($0) }.reduce(0, +) / Double(pixels.count)
        let variance = pixels.map { pow(Double($0) - mean, 2) }.reduce(0, +) / Double(pixels.count)
        let stddev = sqrt(variance)
        return stddev / 255.0
    }

    /// 启发式平台判断（粗略但够搬运场景用）
    private func guessPlatform(from image: CGImage, corners: [CGRect]) -> VideoItem.SourcePlatform? {
        // TikTok: 右下/右上 "TikTok" 文字（白色+半透明背景）— 高对比度 + 偏亮
        // YouTube: 右下 "YouTube" + 播放图标 — 水平布局
        // X/Twitter: 左上角 "X" logo — 黑色/深色背景
        // Instagram: 右上角彩色相机 logo

        // 简单启发式：检测哪个角落有最明显的"非内容"特征
        // 在实际生产中可替换为 CoreML 分类器
        let w = image.width, h = image.height

        // 右下角落亮度判断
        if let brCorner = image.cropping(to: corners[3]) {
            let contrast = computeLocalContrast(brCorner)
            if contrast > 0.4 {
                // TikTok / YouTube 的水印常在右下
                return .tiktok  // 最常见搬运来源，default
            }
        }

        // 右上角落
        if let trCorner = image.cropping(to: corners[1]) {
            let contrast = computeLocalContrast(trCorner)
            if contrast > 0.45 {
                return .instagram
            }
        }

        return nil
    }
}
