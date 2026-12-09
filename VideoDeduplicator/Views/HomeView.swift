import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// 首页 — 应用入口
struct HomeView: View {
    @EnvironmentObject var scanner: VideoScanner
    @EnvironmentObject var settings: AppSettings

    @State private var showResults = false
    @State private var showFileImporter = false
    @State private var showSettings = false
    @State private var photoPickerItems: [PhotosPickerItem] = []

    var body: some View {
        NavigationStack {
            ZStack {
                // 背景渐变
                LinearGradient(
                    colors: [Color(red: 0.08, green: 0.12, blue: 0.2),
                             Color(red: 0.12, green: 0.08, blue: 0.2)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 28) {
                        headerSection
                        actionButtons
                        statusSection
                        recentResultsSection
                        statsSection
                    }
                    .padding()
                }
            }
            .navigationTitle("视频去重")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showResults) {
                if let summary = scanner.lastSummary {
                    ResultsView(summary: summary)
                        .environmentObject(scanner)
                        .environmentObject(settings)
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(settings)
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.movie, .video],
                allowsMultipleSelection: true
            ) { result in
                Task { @MainActor in
                    switch result {
                    case .success(let urls):
                        await scanner.scanFromFiles(urls: urls, settings: settings)
                        if case .completed = scanner.status {
                            showResults = true
                        }
                    case .failure(let err):
                        scanner.reportFailure(err.localizedDescription)
                    }
                }
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(LinearGradient(
                        colors: [.purple, .blue, .cyan],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .frame(width: 90, height: 90)

                Image(systemName: "sparkles.tv")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(.white)
            }

            Text("搬运视频去重")
                .font(.system(size: 28, weight: .bold))

            Text("识别海外搬运素材中的重复视频，一键清理")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 20)
    }

    // MARK: - Action Buttons

    private var actionButtons: some View {
        VStack(spacing: 14) {
            // 主要入口：自己在相册里挑视频
            PhotosPicker(
                selection: $photoPickerItems,
                maxSelectionCount: nil,
                matching: .videos,
                photoLibrary: .shared()
            ) {
                HStack {
                    Image(systemName: "photo.badge.checkmark")
                        .font(.system(size: 22))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("从相册选择视频")
                            .font(.headline)
                        Text("多选搬运素材 · 自动识别重复版本")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer()
                    if scanner.status.isRunning {
                        ProgressView()
                            .tint(.white)
                    }
                }
                .padding()
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(LinearGradient(
                            colors: [.purple.opacity(0.85), .blue.opacity(0.75)],
                            startPoint: .leading, endPoint: .trailing
                        ))
                )
                .foregroundStyle(.white)
            }
            .disabled(scanner.status.isRunning)
            .onChange(of: photoPickerItems) { newItems in
                guard !newItems.isEmpty else { return }
                let items = newItems
                photoPickerItems = []
                Task { @MainActor in
                    // 先把所选视频拷进沙盒（无需相册权限），再统一走文件管线
                    let urls = await PickedVideoImporter.importPickedVideos(items)
                    guard !urls.isEmpty else {
                        scanner.reportFailure("导入失败：无法读取所选视频，请换几个再试")
                        return
                    }
                    await scanner.scanFromFiles(urls: urls, settings: settings)
                    if case .completed = scanner.status {
                        showResults = true
                    }
                }
            }

            // 次要按钮：导入文件 / 打开结果 / 设置
            HStack(spacing: 12) {
                Button {
                    showFileImporter = true
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "folder.badge.plus")
                            .font(.title2)
                        Text("导入文件")
                            .font(.caption)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.white.opacity(0.06))
                    )
                }

                Button {
                    if scanner.lastSummary != nil { showResults = true }
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "list.bullet.rectangle.portrait")
                            .font(.title2)
                        Text("上次结果")
                            .font(.caption)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.white.opacity(0.06))
                    )
                    .disabled(scanner.lastSummary == nil)
                    .opacity(scanner.lastSummary == nil ? 0.4 : 1)
                }

                Button {
                    showSettings = true
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "gearshape")
                            .font(.title2)
                        Text("设置")
                            .font(.caption)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.white.opacity(0.06))
                    )
                }
            }
        }
    }

    // MARK: - 运行状态 / 错误提示（之前缺失，导致"点了没反应"）

    @ViewBuilder
    private var statusSection: some View {
        if scanner.status.isRunning {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(.purple)
                    Text(scanner.status.progressText)
                        .font(.subheadline)
                        .lineLimit(2)
                    Spacer()
                    Button("取消") { scanner.cancel() }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: scanner.status.progress)
                    .tint(.purple)
            }
            .padding()
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.white.opacity(0.08))
            )
        } else if case .failed(let message) = scanner.status {
            VStack(alignment: .leading, spacing: 10) {
                Label("这次没有跑起来", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("知道了") { scanner.dismissError() }
                        .font(.caption)
                }
            }
            .padding()
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.orange.opacity(0.12))
            )
        }
    }

    // MARK: - Recent Results

    @ViewBuilder
    private var recentResultsSection: some View {
        if let summary = scanner.lastSummary {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("上次扫描")
                        .font(.headline)
                    Spacer()
                    Button("查看") { showResults = true }
                        .font(.subheadline)
                        .foregroundStyle(.purple)
                }

                HStack(spacing: 12) {
                    StatCard(title: "扫描总数", value: "\(summary.totalScanned)", icon: "video.stack")
                    StatCard(title: "重复组数", value: "\(summary.duplicateGroups.count)", icon: "square.on.square")
                    StatCard(title: "可释放空间", value: summary.estimatedSavingsText, icon: "externaldrive")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Stats Section

    private var statsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("当前设置")
                .font(.headline)

            VStack(alignment: .leading, spacing: 10) {
                SettingRow(label: "相似度阈值", value: String(format: "%.0f%%", settings.similarityThreshold * 100))
                SettingRow(label: "采样帧数", value: "\(settings.framesPerVideo) 帧/视频")
                SettingRow(label: "采样策略", value: settings.frameSamplingStrategy.displayName)
                SettingRow(label: "保留策略", value: settings.keepStrategy.displayName)
            }
            .padding()
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.white.opacity(0.04))
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 辅助组件

struct StatCard: View {
    let title: String
    let value: String
    let icon: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.purple)
            Text(value)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.white.opacity(0.04))
        )
    }
}

struct SettingRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .fontWeight(.medium)
        }
        .font(.subheadline)
    }
}

extension AppSettings.FrameSampling {
    var displayName: String {
        switch self {
        case .uniform:    return "均匀采样"
        case .keyframes:  return "关键帧"
        case .perceptual: return "感知采样"
        }
    }
}

// MARK: - 相册选择结果落地（不需要相册读取权限）

/// 系统 PhotosPicker 本身就代表用户授权了这几条素材，
/// 所以直接拷贝成沙盒文件，避免走 PHAsset 时被权限静默卡死。
private enum PickedVideoImporter {

    static func importPickedVideos(_ items: [PhotosPickerItem]) async -> [URL] {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("PickedVideos", isDirectory: true)

        // 每次导入前清空，避免上次残留被重复算进去
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var urls: [URL] = []
        urls.reserveCapacity(items.count)

        for (index, item) in items.enumerated() {
            do {
                guard let temp = try await item.loadFileRepresentation(
                    typeIdentifier: UTType.movie.identifier
                ) else { continue }

                // 系统临时文件随时会被回收，必须立刻拷走
                let ext = temp.pathExtension.isEmpty ? "mov" : temp.pathExtension
                let dest = dir.appendingPathComponent(String(format: "%03d", index) + "." + ext)
                try fm.copyItem(at: temp, to: dest)
                urls.append(dest)
            } catch {
                continue
            }
        }
        return urls
    }
}
