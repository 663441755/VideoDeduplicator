import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CoreTransferable

/// 首页：选素材 → 选强度 → 去重处理 → 导出
struct HomeView: View {
    @EnvironmentObject var queue: ProcessingQueue

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var showAdvanced = false
    @State private var showShare = false
    @State private var previewJob: ProcessingJob?

    private var busy: Bool { queue.isProcessing || queue.isImporting }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.08, green: 0.12, blue: 0.2),
                             Color(red: 0.12, green: 0.08, blue: 0.2)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 22) {
                        header
                        presetSection
                        importSection
                        if !queue.jobs.isEmpty { jobsSection }
                        actionSection
                        infoSection
                        Text(versionText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .padding()
                }
            }
            .navigationTitle("视频去重")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showAdvanced) {
                AdvancedOptionsView(queue: queue)
            }
            .sheet(isPresented: $showShare) {
                ShareSheet(items: queue.outputURLs)
            }
            .sheet(item: $previewJob) { job in
                PreviewView(job: job)
                    .environmentObject(queue)
            }
            .fileImporter(
                isPresented: $showFiles,
                allowedContentTypes: [.movie, .video],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    queue.add(urls: urls)
                case .failure(let err):
                    queue.notice = err.localizedDescription
                }
            }
            .alert("提示", isPresented: Binding(
                get: { queue.notice != nil },
                set: { if !$0 { queue.notice = nil } }
            )) {
                Button("好") { queue.notice = nil }
            } message: {
                Text(queue.notice ?? "")
            }
        }
    }

    // MARK: - 版本信息

    private var versionText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "-"
        let build = info["CFBundleVersion"] as? String ?? "-"
        let stamp = info["BuildTimestamp"] as? String ?? ""
        return stamp.isEmpty
            ? "版本 \(version)（\(build)）"
            : "版本 \(version)（\(build)）· 构建于 \(stamp)"
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [.purple, .blue, .cyan],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 82, height: 82)
                Image(systemName: "sparkles.tv")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(.white)
            }
            Text("搬运素材指纹改写")
                .font(.title2.bold())
            Text("对画面 / 音频 / 封装三层扰动，让成品与原片的数字指纹拉开距离")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 12)
    }

    // MARK: - 强度预设

    private var presetSection: some View {
        HStack(spacing: 10) {
            ForEach(DedupPreset.allCases) { preset in
                Button {
                    queue.applyPreset(preset)
                } label: {
                    VStack(spacing: 6) {
                        Text(preset.displayName).font(.headline)
                        Text(preset.subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(queue.preset == preset
                                  ? Color.purple.opacity(0.35)
                                  : Color.white.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(queue.preset == preset ? Color.purple : .clear, lineWidth: 1.5)
                    )
                }
                .disabled(busy)
            }
        }
    }

    // MARK: - 导入

    private var importSection: some View {
        VStack(spacing: 12) {
            PhotosPicker(
                selection: $pickerItems,
                maxSelectionCount: nil,
                matching: .videos,
                photoLibrary: .shared()
            ) {
                HStack {
                    Image(systemName: "photo.badge.plus").font(.system(size: 20))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("从相册选择素材").font(.headline)
                        Text(queue.isImporting ? "正在拷贝进沙盒…" : "多选，支持批量处理")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer()
                    if queue.isImporting { ProgressView().tint(.white) }
                }
                .padding()
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(LinearGradient(colors: [.purple.opacity(0.85), .blue.opacity(0.75)],
                                             startPoint: .leading, endPoint: .trailing))
                )
                .foregroundStyle(.white)
            }
            .disabled(busy)
            .onChange(of: pickerItems) { newItems in
                guard !newItems.isEmpty else { return }
                let items = newItems
                pickerItems = []
                Task { @MainActor in
                    queue.isImporting = true
                    let urls = await PickedVideoImporter.importPickedVideos(items)
                    queue.isImporting = false
                    queue.add(urls: urls)
                }
            }

            HStack(spacing: 12) {
                smallButton(title: "导入文件", icon: "folder.badge.plus") { showFiles = true }
                smallButton(title: "高级参数", icon: "slider.horizontal.3") { showAdvanced = true }
                smallButton(title: "清空列表", icon: "trash") { queue.clear() }
            }
        }
    }

    private func smallButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.06)))
        }
        .disabled(busy && title != "高级参数")
    }

    // MARK: - 任务列表

    private var jobsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("素材列表（\(queue.jobs.count)）").font(.headline)
            ForEach(queue.jobs) { job in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: icon(for: job))
                            .foregroundStyle(color(for: job))
                        Text(job.fileName)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text(job.statusText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if job.status == .done {
                            Image(systemName: "play.circle.fill")
                                .foregroundStyle(.purple)
                        }
                    }
                    if job.status == .running {
                        ProgressView(value: job.progress).tint(.purple)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.04)))
                .contentShape(Rectangle())
                .onTapGesture {
                    if job.status == .done { previewJob = job }
                }
            }
        }
    }

    private func icon(for job: ProcessingJob) -> String {
        switch job.status {
        case .pending: return "clock"
        case .running: return "gearshape"
        case .done:    return "checkmark.circle.fill"
        case .failed:  return "exclamationmark.triangle.fill"
        }
    }

    private func color(for job: ProcessingJob) -> Color {
        switch job.status {
        case .pending: return .secondary
        case .running: return .purple
        case .done:    return .green
        case .failed:  return .orange
        }
    }

    // MARK: - 操作

    private var actionSection: some View {
        VStack(spacing: 10) {
            Button {
                Task { await queue.start() }
            } label: {
                HStack {
                    if queue.isProcessing { ProgressView().tint(.white) }
                    Text(queue.isProcessing ? "正在改写指纹…" : "开始去重处理（\(queue.pendingCount) 个）")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(RoundedRectangle(cornerRadius: 14).fill(
                    queue.pendingCount > 0 && !busy ? Color.purple : Color.gray.opacity(0.3)
                ))
                .foregroundStyle(.white)
            }
            .disabled(queue.pendingCount == 0 || busy)

            HStack(spacing: 12) {
                Button {
                    Task { await queue.saveAllToPhotos() }
                } label: {
                    Label("保存到相册", systemImage: "square.and.arrow.down")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
                }
                .disabled(queue.outputURLs.isEmpty)

                Button {
                    showShare = true
                } label: {
                    Label("分享 / 导出", systemImage: "square.and.arrow.up")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
                }
                .disabled(queue.outputURLs.isEmpty)
            }
        }
    }

    // MARK: - 说明

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("本工具改写的指纹维度").font(.headline)
            Group {
                Text("· 画面：随机偏移裁剪、微旋转、亮度/对比度/饱和度微调")
                Text("· 构图：每条素材的裁剪窗口位置随机，同一批成品构图互不相同")
                Text("· 像素：叠加低透明度噪点，打乱像素级特征")
                Text("· 时序：去头去尾 + 整体变速，改变时长与镜头切换点")
                Text("· 音频：随变速改变音画时序，并重采样重编码为 44.1k / AAC 96k")
                Text("· 封装：剥离元数据，重设码率与 GOP，H.264 重编码")
                Text("· 自检：处理前后各抽 6 帧算 pHash，相似度越低指纹差异越大")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text("提示：请只处理你有权使用的素材；任何工具都无法保证 100% 绕过平台审核。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 高级参数

private struct AdvancedOptionsView: View {
    @ObservedObject var queue: ProcessingQueue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("画面") {
                    Toggle("水平镜像", isOn: $queue.options.mirror)
                    Text("镜像会把字幕和水印文字翻反，带字幕的素材请保持关闭")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Toggle("模糊画布（横屏转竖屏 1080×1920）", isOn: $queue.options.blurCanvas)
                    LabeledSlider(title: "裁剪倍率", value: $queue.options.cropScale, range: 1.0...1.2, format: "%.3f")
                    LabeledSlider(title: "旋转角度", value: $queue.options.rotateDegrees, range: -3...3, format: "%.1f°")
                    LabeledSlider(title: "亮度偏移", value: $queue.options.brightness, range: -0.05...0.05, format: "%.3f")
                    LabeledSlider(title: "对比度", value: $queue.options.contrast, range: 0.9...1.2, format: "%.3f")
                    LabeledSlider(title: "饱和度", value: $queue.options.saturation, range: 0.8...1.3, format: "%.3f")
                    LabeledSlider(title: "噪点强度", value: $queue.options.noise, range: 0...0.08, format: "%.3f")
                }
                Section("时序 / 音频") {
                    LabeledSlider(title: "变速", value: $queue.options.speed, range: 0.9...1.15, format: "%.3f")
                    LabeledSlider(title: "去头（秒）", value: $queue.options.trimHead, range: 0...2, format: "%.2f")
                    LabeledSlider(title: "去尾（秒）", value: $queue.options.trimTail, range: 0...2, format: "%.2f")
                }
                Section("封装") {
                    LabeledSlider(title: "码率 Mbps", value: $queue.options.bitrateMbps, range: 2...12, format: "%.1f")
                    Stepper("目标帧率 \(queue.options.fps)", value: $queue.options.fps, in: 24...60)
                }
            }
            .navigationTitle("高级参数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}

private struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(String(format: format, value)).font(.caption).foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range)
        }
    }
}

// MARK: - 分享

struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - 相册选择结果落地（不需要相册读取权限）

/// Transferable 包装：把系统选择器里的视频拷进 App 沙盒
struct ImportedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent("PickedVideos", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

            let source = received.file
            let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
            let dest = dir.appendingPathComponent(UUID().uuidString + "." + ext)

            // 系统临时文件只在闭包内有效，必须当场拷贝
            if fm.fileExists(atPath: dest.path) { try? fm.removeItem(at: dest) }
            try fm.copyItem(at: source, to: dest)
            return ImportedVideo(url: dest)
        }
    }
}

private enum PickedVideoImporter {
    static func importPickedVideos(_ items: [PhotosPickerItem]) async -> [URL] {
        var urls: [URL] = []
        urls.reserveCapacity(items.count)

        for item in items {
            do {
                if let imported = try await item.loadTransferable(type: ImportedVideo.self) {
                    urls.append(imported.url)
                }
            } catch {
                continue
            }
        }
        return urls
    }
}
