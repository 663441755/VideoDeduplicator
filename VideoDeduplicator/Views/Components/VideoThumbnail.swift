import SwiftUI
import Photos
import AVKit
import UIKit

/// 视频缩略图组件 — 异步加载 + 缓存
struct VideoThumbnail: View {
    let video: VideoItem
    var size: CGSize = CGSize(width: 160, height: 90)
    var cornerRadius: CGFloat = 10
    var showDuration: Bool = true
    var showBadge: Bool = true

    @StateObject private var loader = ThumbnailLoader()

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let image = loader.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholder
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )

            if showDuration {
                durationBadge
                    .padding(6)
            }

            if showBadge {
                HStack(spacing: 4) {
                    if video.watermarkStatus == .hasWatermark {
                        Badge(text: "有平台水印", color: .orange)
                    }
                    if video.sourcePlatform != nil {
                        Badge(text: video.sourcePlatform!.displayName, color: .purple)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .topTrailing)
            }
        }
        .task(id: video.assetID) {
            await loader.load(for: video, targetSize: size)
        }
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(LinearGradient(
                colors: [Color.gray.opacity(0.3), Color.gray.opacity(0.1)],
                startPoint: .top, endPoint: .bottom
            ))
            .overlay {
                Image(systemName: "play.rectangle")
                    .font(.system(size: size.width * 0.3))
                    .foregroundStyle(.white.opacity(0.3))
            }
    }

    private var durationBadge: some View {
        Text(video.durationText)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.black.opacity(0.6))
            .foregroundStyle(.white)
            .clipShape(Capsule())
    }
}

// MARK: - Badge 组件

struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.85))
            .foregroundStyle(.white)
            .clipShape(Capsule())
    }
}

// MARK: - 缩略图加载器

@MainActor
final class ThumbnailLoader: ObservableObject {
    @Published var image: UIImage?
    private var currentRequestID: String = ""

    func load(for video: VideoItem, targetSize: CGSize) async {
        let id = video.assetID
        guard id != currentRequestID else { return }
        currentRequestID = id

        // 清旧图
        image = nil

        do {
            let thumbnail: UIImage
            if let phAsset = video.asset {
                thumbnail = try await loadFromPHAsset(phAsset, targetSize: targetSize)
            } else if let url = video.fileURL {
                thumbnail = try await loadFromURL(url, targetSize: targetSize)
            } else {
                return
            }
            if id == currentRequestID {
                image = thumbnail
            }
        } catch {
            // 保持 nil 展示 placeholder
        }
    }

    private func loadFromPHAsset(_ asset: PHAsset, targetSize: CGSize) async throws -> UIImage {
        try await withCheckedThrowingContinuation { cont in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .opportunistic
            opts.isNetworkAccessAllowed = true
            opts.resizeMode = .fast
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFill,
                options: opts
            ) { image, info in
                if let image = image {
                    cont.resume(returning: image)
                } else if let error = info?[PHImageErrorKey] as? Error {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func loadFromURL(_ url: URL, targetSize: CGSize) async throws -> UIImage {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = targetSize
        let frame = try await generator.image(at: .zero)
        return UIImage(cgImage: frame.image)
    }
}

// MARK: - SourcePlatform 显示名扩展

extension VideoItem.SourcePlatform {
    var displayName: String {
        switch self {
        case .youtube:   return "YouTube"
        case .tiktok:    return "TikTok"
        case .xtwitter:  return "X / Twitter"
        case .instagram:  return "Instagram"
        case .facebook:   return "Facebook"
        case .reddit:    return "Reddit"
        case .unknown:   return "未知来源"
        }
    }
}
