import Foundation
import CoreGraphics
import UIKit

/// 图像预处理：检测并裁掉黑边 / 上下字幕条
///
/// 搬运素材大量带上下黑边（宽银幕压制）或平台字幕条，
/// 这会让整幅画面被压缩，直接污染 32×32 的全局 DCT 低频系数，
/// 导致 pHash 完全对不上。算哈希前先裁掉能显著提升命中率。
enum ImagePreprocessor {

    /// 裁掉四边的暗色条；没有可裁的就返回原图
    /// - Parameters:
    ///   - darkThreshold: 判定为"黑边"的平均亮度上限（0-255）
    ///   - maxTrimRatio: 单边最多裁掉的比例，防止把夜景画面裁坏
    static func cropBlackBars(_ image: CGImage,
                              darkThreshold: UInt8 = 26,
                              maxTrimRatio: CGFloat = 0.30) -> CGImage {
        let pw = 64, ph = 64
        var pixels = [UInt8](repeating: 0, count: pw * ph)

        guard let ctx = CGContext(
            data: &pixels,
            width: pw, height: ph,
            bitsPerComponent: 8,
            bytesPerRow: pw,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return image }

        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(pw), height: CGFloat(ph)))

        var rowMean = [Double](repeating: 0, count: ph)
        var colMean = [Double](repeating: 0, count: pw)

        for y in 0..<ph {
            var sum = 0
            for x in 0..<pw { sum += Int(pixels[y * pw + x]) }
            rowMean[y] = Double(sum) / Double(pw)
        }
        for x in 0..<pw {
            var sum = 0
            for y in 0..<ph { sum += Int(pixels[y * pw + x]) }
            colMean[x] = Double(sum) / Double(ph)
        }

        let dark = Double(darkThreshold)
        let maxTrimRows = Int(Double(ph) * Double(maxTrimRatio))
        let maxTrimCols = Int(Double(pw) * Double(maxTrimRatio))

        var top = 0
        while top < maxTrimRows && rowMean[top] < dark { top += 1 }
        var bottom = ph - 1
        while bottom > ph - 1 - maxTrimRows && rowMean[bottom] < dark { bottom -= 1 }
        var left = 0
        while left < maxTrimCols && colMean[left] < dark { left += 1 }
        var right = pw - 1
        while right > pw - 1 - maxTrimCols && colMean[right] < dark { right -= 1 }

        // 裁过头就放弃（避免把画面主体裁掉）
        guard bottom > top + 4, right > left + 4 else { return image }
        if top == 0 && bottom == ph - 1 && left == 0 && right == pw - 1 { return image }

        // 缩放坐标系 -> 原图坐标系
        let rect = CGRect(
            x: CGFloat(left) / CGFloat(pw) * CGFloat(image.width),
            y: CGFloat(top) / CGFloat(ph) * CGFloat(image.height),
            width: CGFloat(right - left + 1) / CGFloat(pw) * CGFloat(image.width),
            height: CGFloat(bottom - top + 1) / CGFloat(ph) * CGFloat(image.height)
        ).integral

        guard rect.width > 8, rect.height > 8 else { return image }
        return image.cropping(to: rect) ?? image
    }
}
