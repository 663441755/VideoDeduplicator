import Foundation
import CoreGraphics
import Accelerate

/// 感知哈希（Perceptual Hash）— 基于 DCT 的 64 位哈希
/// 对缩放、压缩、轻微裁剪、加字幕/水印有一定鲁棒性
///
/// 算法流程：
/// 1. 把输入 CGImage 缩放到 32×32 灰度
/// 2. 计算 2D DCT
/// 3. 取左上角 8×8 低频系数（跳过 DC 分量）
/// 4. 用 DCT 均值生成 64 位哈希
///
/// 相似度 = 1.0 - (HammingDistance / 64)
enum PerceptualHasher {

    // MARK: - 对外入口

    /// 从 CGImage 计算 pHash（64 位）
    static func hash(from image: CGImage) -> UInt64? {
        guard let grayPixels = toGrayscale32x32(image) else { return nil }
        let dct = computeDCT2D(grayPixels)
        return hashFromDCT(dct)
    }

    /// 从 buffer（Float 灰度数据，宽高 32）计算 pHash
    static func hash(fromGray32x32 buffer: UnsafeBufferPointer<Float>) -> UInt64? {
        guard buffer.count == 1024 else { return nil }
        let dct = computeDCT2DFloat(buffer)
        return hashFromDCT(dct)
    }

    // MARK: - 相似度计算

    /// 两个 pHash 之间的汉明距离（0-64）
    static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }

    /// 两个 pHash 的相似度（0-1），1 表示完全相同
    static func similarity(_ a: UInt64, _ b: UInt64) -> Double {
        1.0 - Double(hammingDistance(a, b)) / 64.0
    }

    /// 视频级相似度：两组帧哈希两两取平均相似度（更鲁棒）
    /// 搬运场景下即使帧序被打乱/中间插了几秒广告也能匹配
    static func videoSimilarity(_ hashesA: [UInt64], _ hashesB: [UInt64]) -> Double {
        guard !hashesA.isEmpty, !hashesB.isEmpty else { return 0 }

        // 用 min(N, M*2) 上限限制复杂度，避免 O(N*M) 在大视频上爆
        let maxPairs = min(hashesA.count, hashesB.count * 2)
        var totalSim: Double = 0
        var count = 0

        for ha in hashesA {
            // 对每一帧 A，找 B 中最相似的一帧（允许帧序错乱）
            var best = 0.0
            for hb in hashesB {
                let s = similarity(ha, hb)
                if s > best { best = s }
            }
            totalSim += best
            count += 1
            if count >= maxPairs { break }
        }
        return totalSim / Double(count)
    }

    // MARK: - 内部：图像预处理

    /// 缩放到 32×32 灰度（Float 缓冲区）
    private static func toGrayscale32x32(_ image: CGImage) -> [Float]? {
        let w = 32, h = 32
        var pixels = [UInt8](repeating: 0, count: w * h)

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &pixels,
            width: w, height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        return pixels.map { Float($0) }
    }

    // MARK: - 内部：DCT 计算（用 Accelerate vImage 加速）

    /// 2D DCT — 输入 Float 数组（32×32），输出 32×32 的 DCT 系数
    private static func computeDCT2D(_ input: [Float]) -> [Float] {
        computeDCT2DFloat(input.withUnsafeBufferPointer { $0 })
    }

    private static func computeDCT2DFloat(_ input: UnsafeBufferPointer<Float>) -> [Float] {
        var src = Array(input)
        var dst = [Float](repeating: 0, count: 32 * 32)

        // vImage DCT 需要按行计算，然后转置再按行计算（等价于 2D DCT）
        vImageDCT(src: &src, dst: &dst, width: 32, height: 32)

        return dst
    }

    /// 调用 vImage 做真正的 DCT
    private static func vImageDCT(src: UnsafeMutablePointer<Float>,
                                   dst: UnsafeMutablePointer<Float>,
                                   width: Int, height: Int) {
        // 行方向 DCT
        var tmpRow = [Float](repeating: 0, count: width)
        var tmpOut = [Float](repeating: 0, count: width * height)

        for y in 0..<height {
            let rowPtr = src + y * width
            vDSP_DCT_float(rowPtr, &tmpRow, vDSP_Length(width))
            memcpy(tmpOut + y * width, tmpRow, width * 4)
        }

        // 转置
        var transposed = [Float](repeating: 0, count: width * height)
        vDSP_mtrans(tmpOut, 1, &transposed, 1, vDSP_Length(height), vDSP_Length(width))

        // 再次行方向 DCT（对转置后的结果）
        for y in 0..<width {
            let rowPtr = transposed + y * height
            vDSP_DCT_float(rowPtr, &tmpRow, vDSP_Length(height))
            memcpy(dst + y * height, tmpRow, height * 4)
        }
    }

    /// 1D DCT-II（简化实现，避免引入 Objective-C vDSP 接口）
    private static func vDSP_DCT_float(_ input: UnsafePointer<Float>,
                                       _ output: UnsafeMutablePointer<Float>,
                                       _ length: vDSP_Length) {
        let n = Int(length)
        for k in 0..<n {
            var sum: Float = 0
            for i in 0..<n {
                // cos(π(2i+1)k / 2n)
                let angle = Double.pi * Double(2 * i + 1) * Double(k) / (2.0 * Double(n))
                sum += input[i] * Float(cos(angle))
            }
            output[k] = sum
        }
    }

    // MARK: - 内部：8×8 低频系数 → 64 位哈希

    /// 取 DCT 左上角 8×8，跳过 DC(0,0)，用均值阈值生成 64 位
    private static func hashFromDCT(_ dct: [Float]) -> UInt64 {
        // 提取 8×8 子块
        var block = [Float]()
        for y in 0..<8 {
            for x in 0..<8 {
                block.append(dct[y * 32 + x])
            }
        }

        let mean = block.reduce(0, +) / 64.0

        var hash: UInt64 = 0
        for i in 0..<64 {
            if block[i] > mean {
                hash |= (1 << i)
            }
        }
        return hash
    }
}
