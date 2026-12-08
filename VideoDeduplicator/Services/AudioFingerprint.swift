import Foundation
import AVFoundation

/// 音频指纹 — 把音轨压缩成固定长度的能量包络 + 过零率包络
///
/// 作用：抓「画面被换掉、但音频同源」的搬运版本。
/// 这是纯画面哈希抓不到的一类重复（换封面、换开场、插片头）。
struct AudioFingerprint {
    var envelope: [Float]   // 64 段能量包络（已归一化）
    var zcr: [Float]        // 64 段过零率包络

    /// 两个音频指纹的相似度（0-1），允许 ±4 段的错位（约 ±6% 时长偏移）
    static func similarity(_ a: AudioFingerprint, _ b: AudioFingerprint) -> Double {
        guard !a.envelope.isEmpty, !b.envelope.isEmpty,
              a.envelope.count == b.envelope.count else { return 0 }

        var best: Double = 0
        for shift in -4...4 {
            let envCorr = correlation(a.envelope, b.envelope, shift: shift)
            let zcrCorr = correlation(a.zcr, b.zcr, shift: shift)
            let combined = envCorr * 0.75 + zcrCorr * 0.25
            if combined > best { best = combined }
        }
        return max(0, min(1, best))
    }

    /// 皮尔逊相关系数（只在重叠区间计算）
    private static func correlation(_ a: [Float], _ b: [Float], shift: Int) -> Double {
        let n = min(a.count, b.count)
        var sumA = 0.0, sumB = 0.0, sumAB = 0.0, sumA2 = 0.0, sumB2 = 0.0
        var count = 0

        for i in 0..<n {
            let j = i + shift
            guard j >= 0, j < b.count else { continue }
            let x = Double(a[i]), y = Double(b[j])
            sumA += x; sumB += y
            sumAB += x * y
            sumA2 += x * x; sumB2 += y * y
            count += 1
        }

        guard count >= 8 else { return 0 }
        let cnt = Double(count)
        let numerator = sumAB - (sumA * sumB / cnt)
        let denomA = sumA2 - (sumA * sumA / cnt)
        let denomB = sumB2 - (sumB * sumB / cnt)
        let denom = sqrt(max(denomA, 0) * max(denomB, 0))
        guard denom > 1e-6 else { return 0 }
        return max(0, numerator / denom)
    }

    /// 线性重采样到固定段数，并按峰值归一化（抵消音量/编码差异）
    static func resample(_ src: [Float], to n: Int) -> [Float] {
        guard !src.isEmpty, n > 1 else { return [] }
        if src.count == n { return normalize(src) }

        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let pos = Double(i) * Double(src.count - 1) / Double(n - 1)
            let i0 = Int(floor(pos))
            let i1 = min(i0 + 1, src.count - 1)
            let t = Float(pos - Double(i0))
            out[i] = src[i0] * (1 - t) + src[i1] * t
        }
        return normalize(out)
    }

    private static func normalize(_ v: [Float]) -> [Float] {
        guard let peak = v.max(), peak > 1e-5 else { return v }
        return v.map { $0 / peak }
    }
}

/// 音频指纹提取器 — 用 AVAssetReader 流式解码，内存占用恒定
actor AudioFingerprintExtractor {

    private let bins = 64
    private let sampleRate: Double = 8000
    private let windowSeconds: Double = 0.5

    func fingerprint(from asset: AVAsset) async -> AudioFingerprint? {
        guard let track = asset.tracks(withMediaType: .audio).first else { return nil }
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1
        ]

        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        let windowSize = Int(sampleRate * windowSeconds)
        var window = [Float]()
        window.reserveCapacity(windowSize)
        var envelope = [Float]()
        var zcr = [Float]()

        while let sampleBuffer = output.copyNextSampleBuffer() {
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }

            var length = 0
            var pointer: UnsafeMutablePointer<Int8>?
            let status = CMBlockBufferGetDataPointer(
                blockBuffer,
                atOffset: 0,
                lengthAtOffsetOut: nil,
                totalLengthOut: &length,
                dataPointerOut: &pointer
            )
            guard status == noErr, let base = pointer else { continue }

            let sampleCount = length / MemoryLayout<Float>.size
            let floats = UnsafeRawPointer(base).assumingMemoryBound(to: Float.self)

            for i in 0..<sampleCount {
                window.append(floats[i])
                if window.count >= windowSize {
                    let (energy, crossing) = Self.analyze(window)
                    envelope.append(energy)
                    zcr.append(crossing)
                    window.removeAll(keepingCapacity: true)
                }
            }
        }
        reader.cancelReading()

        guard envelope.count >= 8 else { return nil }

        return AudioFingerprint(
            envelope: AudioFingerprint.resample(envelope, to: bins),
            zcr: AudioFingerprint.resample(zcr, to: bins)
        )
    }

    private static func analyze(_ samples: [Float]) -> (Float, Float) {
        guard !samples.isEmpty else { return (0, 0) }
        var sumSquares: Float = 0
        var crossings: Float = 0
        var previous = samples[0]

        for s in samples {
            sumSquares += s * s
            if (s >= 0) != (previous >= 0) { crossings += 1 }
            previous = s
        }

        let rms = sqrt(sumSquares / Float(samples.count))
        let zeroCrossRate = crossings / Float(samples.count)
        return (rms, zeroCrossRate)
    }
}
