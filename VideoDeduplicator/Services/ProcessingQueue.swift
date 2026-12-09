import Foundation
import Photos
import SwiftUI

/// 批量处理队列
@MainActor
final class ProcessingQueue: ObservableObject {

    @Published var jobs: [ProcessingJob] = []
    @Published var preset: DedupPreset = .standard
    @Published var options: ProcessingOptions = ProcessingOptions.options(for: .standard)
    @Published var isProcessing = false
    @Published var isImporting = false
    @Published var notice: String?

    private let rewriter = FingerprintRewriter()

    var pendingCount: Int { jobs.filter { $0.status == .pending }.count }
    var doneJobs: [ProcessingJob] { jobs.filter { $0.status == .done } }
    var outputURLs: [URL] { doneJobs.compactMap { $0.outputURL } }

    func applyPreset(_ preset: DedupPreset) {
        self.preset = preset
        self.options = ProcessingOptions.options(for: preset)
    }

    func add(urls: [URL]) {
        guard !urls.isEmpty else {
            notice = "没有读到可导入的视频"
            return
        }
        for url in urls {
            jobs.append(ProcessingJob(inputURL: url))
        }
    }

    func clear() {
        jobs.removeAll()
    }

    /// 逐个处理（每个视频用不同的随机抖动参数）
    func start() async {
        guard !isProcessing else { return }
        isProcessing = true
        defer { isProcessing = false }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DedupOutput", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        for index in jobs.indices {
            guard jobs[index].status == .pending || jobs[index].status == .failed else { continue }

            jobs[index].status = .running
            jobs[index].progress = 0
            jobs[index].errorMessage = nil

            let input = jobs[index].inputURL
            let output = dir.appendingPathComponent("dedup_\(UUID().uuidString).mp4")
            let jobID = jobs[index].id
            let opts = options.randomized()

            do {
                try await rewriter.rewrite(input: input, output: output, options: opts) { p in
                    Task { @MainActor [weak self] in
                        guard let self,
                              let i = self.jobs.firstIndex(where: { $0.id == jobID }) else { return }
                        self.jobs[i].progress = p
                    }
                }

                if let i = jobs.firstIndex(where: { $0.id == jobID }) {
                    jobs[i].outputURL = output
                    jobs[i].progress = 1
                    jobs[i].status = .done
                }

                // 指纹自检：处理后 vs 原片
                let sim = await FingerprintSelfCheck.similarity(original: input, processed: output)
                if let i = jobs.firstIndex(where: { $0.id == jobID }) {
                    jobs[i].fingerprintSimilarity = sim
                }
            } catch {
                if let i = jobs.firstIndex(where: { $0.id == jobID }) {
                    jobs[i].status = .failed
                    jobs[i].errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// 保存单个成品到相册
    func saveToPhotos(_ url: URL?) async {
        guard let url else { return }

        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else {
            notice = "需要相册写入权限才能保存，请在系统设置中开启"
            return
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            notice = "已保存到相册"
        } catch {
            notice = "保存失败：\(error.localizedDescription)"
        }
    }

    /// 保存全部成品到相册
    func saveAllToPhotos() async {
        let urls = outputURLs
        guard !urls.isEmpty else {
            notice = "还没有可保存的成品"
            return
        }

        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else {
            notice = "需要相册写入权限才能保存，请在系统设置中开启"
            return
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                for url in urls {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                }
            }
            notice = "已保存 \(urls.count) 个视频到相册"
        } catch {
            notice = "保存失败：\(error.localizedDescription)"
        }
    }
}
