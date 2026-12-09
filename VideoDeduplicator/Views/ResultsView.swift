import SwiftUI
import Photos
import UniformTypeIdentifiers

/// 去重结果汇总页 — 扫描完成后展示
struct ResultsView: View {
    @EnvironmentObject var scanner: VideoScanner
    @EnvironmentObject var settings: AppSettings

    @State var summary: ScanSummary
    @State private var selectedGroup: DuplicateGroup?
    @State private var showAutoMarkAlert = false
    @State private var showDeleteConfirm = false
    @State private var isDeleting = false
    @State private var exportURL: URL?
    @State private var showExportSheet = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    summaryHeader
                    duplicateGroupsSection
                    uniqueVideosSection
                }
                .padding()
            }
            .background(Color.black)
            .navigationTitle("去重结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            showAutoMarkAlert = true
                        } label: {
                            Label("智能标记删除", systemImage: "wand.and.stars")
                        }
                        Button {
                            if let url = StorageService.shared.exportJSON(summary: summary, sourceTag: settings.defaultSourceTag) {
                                exportURL = url
                                showExportSheet = true
                            }
                        } label: {
                            Label("导出 JSON 报告", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            if let url = StorageService.shared.exportManifest(summary: summary, sourceTag: settings.defaultSourceTag) {
                                exportURL = url
                                showExportSheet = true
                            }
                        } label: {
                            Label("导出发布清单 (CSV)", systemImage: "doc.text")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }

                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        scanner.reset()
                    }
                }
            }
            .confirmationDialog("确认删除？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("删除重复项", role: .destructive) {
                    Task { await performDeletions() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将从相册中移除 \(itemsToDeleteCount) 个重复视频，释放约 \(summary.estimatedSavingsText)")
            }
            .alert("智能标记完成", isPresented: $showAutoMarkAlert) {
                Button("好") {}
            } message: {
                Text("已根据「\(settings.keepStrategy.displayName)」策略\n自动为每组推荐保留项")
            }
            .sheet(item: $selectedGroup) { group in
                GroupDetailView(group: .constant(group))
                    .environmentObject(settings)
            }
            .sheet(isPresented: $showExportSheet) {
                if let url = exportURL {
                    ActivityView(activityItems: [url])
                }
            }
        }
    }

    // MARK: - Summary Header

    private var summaryHeader: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("扫描汇总")
                    .font(.headline)
                Spacer()
                Text(String(format: "去重率 %.1f%%", summary.deduplicationRate * 100))
                    .font(.subheadline)
                    .foregroundStyle(summary.deduplicationRate > 0.3 ? .orange : .green)
            }

            HStack(spacing: 14) {
                SummaryMetric(value: summary.totalScanned, label: "扫描数", icon: "video")
                SummaryMetric(value: summary.duplicateGroups.count, label: "重复组", icon: "square.on.square")
                SummaryMetric(value: summary.uniqueVideos.count, label: "唯一视频", icon: "checkmark.circle")
            }

            // 可释放空间 + 清理按钮
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("预估可释放")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(summary.estimatedSavingsText)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.green)
                }
                Spacer()

                if !isDeleting {
                    Button {
                        showDeleteConfirm = true
                    } label: {
                        Text("一键清理")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.red)
                            .clipShape(Capsule())
                    }
                    .disabled(itemsToDeleteCount == 0)
                    .opacity(itemsToDeleteCount == 0 ? 0.4 : 1)
                } else {
                    ProgressView()
                        .tint(.white)
                }
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(
                    colors: [Color.white.opacity(0.08), Color.white.opacity(0.03)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
        )
    }

    // MARK: - Duplicate Groups

    @ViewBuilder
    private var duplicateGroupsSection: some View {
        if !summary.duplicateGroups.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("重复视频组")
                        .font(.headline)
                    Spacer()
                    Text("\(summary.duplicateGroups.count) 组")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(summary.duplicateGroups) { group in
                    DuplicateGroupCard(group: group)
                        .onTapGesture { selectedGroup = group }
                        .contextMenu {
                            Button { selectedGroup = group } label: {
                                Label("查看对比", systemImage: "eye")
                            }
                        }
                }
            }
        } else {
            emptyState
        }
    }

    // MARK: - Unique Videos

    @ViewBuilder
    private var uniqueVideosSection: some View {
        if !summary.uniqueVideos.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("唯一视频")
                        .font(.headline)
                    Spacer()
                    Text("\(summary.uniqueVideos.count) 个")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(summary.uniqueVideos.prefix(9)) { video in
                        VideoThumbnail(video: video, size: CGSize(width: 120, height: 68), showBadge: false)
                    }
                }

                if summary.uniqueVideos.count > 9 {
                    Text("还有 \(summary.uniqueVideos.count - 9) 个...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal")
                .font(.system(size: 56))
                .foregroundStyle(.green)
            Text("全部都是唯一视频 🎉")
                .font(.headline)
            Text("没有检测到重复，你的素材库非常干净")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("本次共扫描 \(summary.totalScanned) 个视频")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - Deletion Helpers

    private var itemsToDeleteCount: Int {
        summary.duplicateGroups.flatMap { g in
            g.videos.filter { $0.keepDecision == .remove }
        }.count
    }

    @MainActor
    private func performDeletions() async {
        isDeleting = true
        defer { isDeleting = false }

        // 先应用自动标记（如果还没标记的话）
        scanner.autoMarkDeletions(in: &summary)

        let toRemoveIDs = Set(summary.duplicateGroups.flatMap { g in
            g.videos.filter { $0.keepDecision == .remove }.map { $0.id }
        })

        do {
            let count = try await scanner.performDeletions(in: summary)
            summary.duplicateGroups = summary.duplicateGroups.compactMap { group -> DuplicateGroup? in
                var g = group
                g.videos.removeAll { toRemoveIDs.contains($0.id) }
                return g.videos.count >= 2 ? g : nil
            }
            summary.totalScanned = max(0, summary.totalScanned - count)
        } catch {
            // 权限或其他错误
        }
    }
}

// MARK: - Summary Metric

struct SummaryMetric: View {
    let value: Int
    let label: String
    let icon: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .foregroundStyle(.purple)
            Text("\(value)")
                .font(.system(size: 18, weight: .bold))
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Duplicate Group Card

struct DuplicateGroupCard: View {
    let group: DuplicateGroup

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // 缩略图预览（前 3 个）
            ZStack {
                HStack(spacing: -6) {
                    ForEach(Array(group.videos.prefix(3).enumerated()), id: \.offset) { idx, video in
                        VideoThumbnail(video: video, size: CGSize(width: 90, height: 54), showBadge: false)
                            .rotationEffect(.degrees(Double(idx - 1) * 2))
                            .zIndex(Double(idx))
                    }
                }

                if group.count > 3 {
                    Text("+\(group.count - 3)")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.7))
                        .clipShape(Capsule())
                        .offset(y: 35)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("\(group.count) 个重复")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(String(format: "相似度 %.0f%%", group.similarityScore * 100))
                        .font(.caption)
                        .foregroundStyle(similarityColor)
                }

                HStack(spacing: 6) {
                    Badge(text: group.estimatedSavingsText, color: .green)
                    if group.recommendedKeepID != nil {
                        Badge(text: "已推荐保留", color: .blue)
                    }
                }

                Text("点击查看详细对比 →")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.white.opacity(0.05))
        )
    }

    private var similarityColor: Color {
        if group.similarityScore > 0.8 { return .green }
        if group.similarityScore > 0.6 { return .yellow }
        return .orange
    }
}

// MARK: - UIActivityViewController 包装

struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
