import SwiftUI

/// 设置页 — 去重参数 + 搬运场景选项
struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                // MARK: - 去重参数

                Section("去重精度") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("相似度阈值")
                            Spacer()
                            Text(String(format: "%.0f%%", settings.similarityThreshold * 100))
                                .foregroundStyle(.purple)
                                .fontWeight(.semibold)
                        }
                        Slider(value: $settings.similarityThreshold, in: 0.4...0.9, step: 0.05) {
                            Text("阈值")
                        }
                        Text(thresholdHint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Stepper(value: $settings.framesPerVideo, in: 3...30) {
                        HStack {
                            Text("采样帧数")
                            Spacer()
                            Text("\(settings.framesPerVideo) 帧 / 视频")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Picker("采样策略", selection: $settings.frameSamplingStrategy) {
                        ForEach(AppSettings.FrameSampling.allCases) { s in
                            Text(s.displayName).tag(s)
                        }
                    }
                }

                // MARK: - 保留策略

                Section("智能保留") {
                    Picker("保留策略", selection: $settings.keepStrategy) {
                        ForEach(AppSettings.KeepStrategy.allCases) { s in
                            Text(s.displayName).tag(s)
                        }
                    }

                    Text(keepStrategyHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // MARK: - 搬运场景专用

                Section("搬运场景") {
                    Toggle("自动检测海外平台水印", isOn: $settings.autoDetectWatermark)
                    Toggle("扫描后生成发布清单 (CSV)", isOn: $settings.autoGenerateManifest)

                    HStack {
                        Text("默认来源标签")
                        Spacer()
                        TextField("mixed", text: $settings.defaultSourceTag)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 120)
                    }
                }

                // MARK: - 操作

                Section {
                    Button("重置为搬运场景推荐参数") {
                        settings.resetToRecommended()
                    }
                    .foregroundStyle(.purple)

                    Button("清除哈希缓存") {
                        StorageService.shared.clearHashCache()
                    }
                    .foregroundStyle(.orange)
                }

                // MARK: - 关于

                Section {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("1.0.0")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("签名方式")
                        Spacer()
                        Text("企业证书")
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("去重核心：pHash (Perceptual Hashing)\n适用于海外→国内搬运素材整理")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .tint(.purple)
        }
    }

    private var thresholdHint: String {
        switch settings.similarityThreshold {
        case ..<0.55: return "宽松：同一事件不同剪辑版本也会判定重复（可能误伤）"
        case 0.55..<0.75: return "适中：适合搬运场景，转码/压缩/加字幕仍能识别"
        default: return "严格：几乎完全相同才算重复（保守，不会误伤）"
        }
    }

    private var keepStrategyHint: String {
        switch settings.keepStrategy {
        case .highestResolution: return "适合画质敏感内容"
        case .longestDuration:   return "适合完整事件内容"
        case .largestFile:       return "适合源文件质量更好的情况"
        case .noWatermark:       return "搬运场景推荐：优先无水印版本，方便二次处理"
        case .newest:            return "适合持续迭代内容"
        }
    }
}
