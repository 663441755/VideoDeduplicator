import SwiftUI
import AVKit
import Photos

/// 重复组详情页 — 横向对比每个视频
struct GroupDetailView: View {
    @Binding var group: DuplicateGroup
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var player: AVPlayer?
    @State private var selectedVideoID: UUID?
    @State private var isPlaying = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    headerSection
                    playerSection
                    comparisonList
                    pairSimilaritiesSection
                }
                .padding()
            }
            .background(Color.black)
            .navigationTitle("对比详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(group.count) 个相似视频")
                    .font(.headline)
                Spacer()
                Text(String(format: "相似度 %.0f%%", group.similarityScore * 100))
                    .font(.subheadline)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.purple.opacity(0.3))
                    .clipShape(Capsule())
            }

            Text("点击"播放"按钮可以预览视频内容")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Player

    @ViewBuilder
    private var playerSection: some View {
        if let video = currentVideo {
            ZStack {
                VideoThumbnail(video: video, size: CGSize(width: 400, height: 225))

                // 播放覆盖层
                Button {
                    togglePlay(video)
                } label: {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 60))
                        .foregroundStyle(.white)
                        .shadow(radius: 8)
                }
            }
            .frame(maxWidth: .infinity)

            if isPlaying, let p = player {
                PlayerViewControllerRepresentable(player: p)
                    .frame(height: 225)
                    .transition(.opacity)
            }
        }
    }

    // MARK: - Comparison List

    private var comparisonList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("视频列表")
                .font(.headline)

            ForEach(group.videos) { video in
                VideoComparisonRow(
                    video: video,
                    isSelected: selectedVideoID == video.id,
                    isRecommended: group.recommendedKeepID == video.id,
                    onTap: {
                        selectedVideoID = video.id
                        isPlaying = false
                    },
                    onPlay: {
                        selectedVideoID = video.id
                        togglePlay(video)
                    }
                )
            }
        }
    }

    // MARK: - Pair Similarities

    @ViewBuilder
    private var pairSimilaritiesSection: some View {
        if !group.pairSimilarities.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("两两相似度")
                    .font(.headline)

                ForEach(Array(group.pairSimilarities.prefix(6).enumerated()), id: \.offset) { _, pair in
                    HStack {
                        if let a = group.videos.first(where: { $0.id == pair.0 }),
                           let b = group.videos.first(where: { $0.id == pair.1 }) {
                            Text(a.fileName.replacingOccurrences(of: ".mp4", with: ""))
                                .lineLimit(1)
                                .font(.caption2)
                                .frame(maxWidth: 100, alignment: .leading)
                            Image(systemName: "arrow.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(b.fileName.replacingOccurrences(of: ".mp4", with: ""))
                                .lineLimit(1)
                                .font(.caption2)
                                .frame(maxWidth: 100, alignment: .leading)
                            Spacer()
                            Text(String(format: "%.0f%%", pair.2 * 100))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(similarityColor(pair.2))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private var currentVideo: VideoItem? {
        if let id = selectedVideoID,
           let v = group.videos.first(where: { $0.id == id }) {
            return v
        }
        // 默认展示推荐保留的
        if let id = group.recommendedKeepID,
           let v = group.videos.first(where: { $0.id == id }) {
            return v
        }
        return group.videos.first
    }

    private func togglePlay(_ video: VideoItem) {
        if isPlaying {
            player?.pause()
            isPlaying = false
            return
        }

        // 构建 AVPlayerItem
        Task { @MainActor in
            let asset = try? await loadAsset(for: video)
            if let asset = asset {
                player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                player?.play()
                isPlaying = true
            }
        }
    }

    private func loadAsset(for video: VideoItem) async throws -> AVAsset {
        if let url = video.fileURL { return AVURLAsset(url: url) }
        if let phAsset = video.asset {
            return try await withCheckedThrowingContinuation { cont in
                let opts = PHVideoRequestOptions()
                opts.isNetworkAccessAllowed = true
                PHImageManager.default().requestAVAsset(forVideo: phAsset, options: opts) { asset, _, err in
                    if let asset = asset { cont.resume(returning: asset) }
                    else { cont.resume(throwing: err ?? NSError(domain: "player", code: -1)) }
                }
            }
        }
        throw NSError(domain: "GroupDetail", code: -1)
    }

    private func similarityColor(_ s: Double) -> Color {
        if s > 0.8 { return .green }
        if s > 0.6 { return .yellow }
        return .orange
    }
}

// MARK: - Video Comparison Row

struct VideoComparisonRow: View {
    let video: VideoItem
    let isSelected: Bool
    let isRecommended: Bool
    let onTap: () -> Void
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                VideoThumbnail(video: video, size: CGSize(width: 140, height: 80), showBadge: false)
                    .overlay {
                        Circle()
                            .fill(.black.opacity(0.5))
                            .overlay {
                                Image(systemName: "play.fill")
                                    .foregroundStyle(.white)
                                    .font(.system(size: 16))
                            }
                            .frame(width: 32, height: 32)
                    }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(video.fileName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if isRecommended {
                        Badge(text: "推荐保留", color: .blue)
                    }
                }

                HStack(spacing: 8) {
                    InfoChip(text: video.resolutionText, icon: "rectangle.3.group.bubble")
                    InfoChip(text: video.durationText, icon: "clock")
                    InfoChip(text: video.fileSizeText, icon: "internaldrive")
                }

                HStack(spacing: 6) {
                    if video.watermarkStatus == .hasWatermark {
                        Badge(text: "有平台水印", color: .orange)
                    } else if video.watermarkStatus == .none {
                        Badge(text: "无水印", color: .green)
                    }
                    if let p = video.sourcePlatform {
                        Badge(text: p.displayName, color: .purple)
                    }
                }
            }
            Spacer()
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isSelected ? Color.purple.opacity(0.15) : Color.white.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? Color.purple.opacity(0.6) : Color.clear, lineWidth: 1.5)
        )
        .onTapGesture(perform: onTap)
    }
}

// MARK: - Info Chip

struct InfoChip: View {
    let text: String
    let icon: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9))
            Text(text)
                .font(.system(size: 10))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.white.opacity(0.1))
        .clipShape(Capsule())
        .foregroundStyle(.secondary)
    }
}

// MARK: - AVPlayer 包装

struct PlayerViewControllerRepresentable: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.showsPlaybackControls = true
        return vc
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {}
}
