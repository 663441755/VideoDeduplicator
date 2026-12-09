import SwiftUI
import AVKit

/// 处理效果预览：成品 / 原片随时切换对比
struct PreviewView: View {
    let job: ProcessingJob
    @EnvironmentObject var queue: ProcessingQueue
    @Environment(\.dismiss) private var dismiss

    @State private var showProcessed = true
    @State private var player: AVPlayer?
    @State private var showShare = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Picker("对比", selection: $showProcessed) {
                    Text("成品").tag(true)
                    Text("原片").tag(false)
                }
                .pickerStyle(.segmented)

                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color.black)
                    if let player {
                        VideoPlayer(player: player)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(9.0 / 16.0, contentMode: .fit)

                if let sim = job.fingerprintSimilarity {
                    HStack {
                        Text("指纹相似度")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(sim * 100))%")
                            .font(.headline)
                            .foregroundStyle(sim < 0.6 ? .green : .orange)
                    }
                    .font(.subheadline)

                    Text(sim < 0.6
                         ? "指纹已明显偏离原片；越接近 0% 差异越大"
                         : "偏离偏小，建议切到「深度」强度重跑")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let output = job.outputURL {
                    HStack {
                        Text("成品大小").foregroundStyle(.secondary)
                        Spacer()
                        Text(sizeText(output))
                        Text("原片 \(sizeText(job.inputURL))")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }

                HStack(spacing: 12) {
                    Button {
                        Task { await queue.saveToPhotos(job.outputURL) }
                    } label: {
                        Label("保存成品", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.purple.opacity(0.3)))
                    }

                    Button {
                        showShare = true
                    } label: {
                        Label("分享成品", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
                    }
                }
                .font(.subheadline)

                Spacer()
            }
            .padding()
            .navigationTitle("效果预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { load() }
            .onDisappear { player?.pause() }
            .onChange(of: showProcessed) { _ in load() }
            .sheet(isPresented: $showShare) {
                if let output = job.outputURL {
                    ShareSheet(items: [output])
                }
            }
        }
    }

    private func load() {
        let url = (showProcessed ? job.outputURL : job.inputURL) ?? job.inputURL
        if let player {
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
            player.play()
        } else {
            let p = AVPlayer(url: url)
            player = p
            p.play()
        }
    }

    private func sizeText(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}
