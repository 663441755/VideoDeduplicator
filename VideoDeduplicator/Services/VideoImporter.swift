import Foundation
import PhotosUI
import UniformTypeIdentifiers

/// 把系统相册选择器的结果落地成 App 沙盒内的视频文件
///
/// 关键设计：走「文件拷贝」而不是 PHAsset。
/// 系统 PhotosPicker 本身就代表用户授权了这几条素材，
/// 因此整条链路**不需要相册读取权限**，也就不会出现
/// 「选完没反应」这种被权限静默卡死的情况。
enum VideoImporter {

    static func importPickedVideos(_ items: [PhotosPickerItem]) async -> [URL] {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("PickedVideos", isDirectory: true)

        // 每次导入前清空，避免上次的残留文件被重复算进去
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var urls: [URL] = []
        urls.reserveCapacity(items.count)

        for (index, item) in items.enumerated() {
            do {
                guard let temp = try await item.loadFileRepresentation(
                    typeIdentifier: UTType.movie.identifier
                ) else { continue }

                // 系统给的临时文件随时会被回收，必须立刻拷走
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
