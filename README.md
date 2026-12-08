# VideoDeduplicator · iOS 搬运视频去重

> 海外平台（YouTube/TikTok/X 等）搬运到国内平台前，批量识别并清理重复视频素材。

---

## 项目结构

```
VideoDeduplicator/
├── App/                      # SwiftUI 应用入口
│   └── VideoDeduplicatorApp.swift
├── Models/                   # 数据模型
│   ├── VideoItem.swift       # 视频条目（含搬运专用字段）
│   ├── DuplicateGroup.swift  # 重复组 + ScanSummary
│   └── AppSettings.swift     # 全局设置（阈值/采样/保留策略）
├── Services/                 # 核心服务
│   ├── HashAlgorithms/
│   │   └── PerceptualHasher.swift   # 64位 DCT pHash
│   ├── FrameExtractor.swift         # AVAsset 抽帧器
│   ├── DeduplicationEngine.swift    # Union-Find 去重分组
│   ├── WatermarkDetector.swift      # 水印检测 + 海外平台识别
│   ├── VideoScanner.swift           # 主调度器（@MainActor）
│   └── StorageService.swift         # CSV/JSON 导出 + 哈希缓存
├── Views/                    # SwiftUI 界面
│   ├── Components/
│   │   └── VideoThumbnail.swift     # 缩略图组件
│   ├── HomeView.swift               # 首页
│   ├── ResultsView.swift            # 结果汇总 + 一键清理
│   ├── GroupDetailView.swift        # 组内横向对比详情
│   └── SettingsView.swift           # 设置页
└── Resources/
    ├── Info.plist           # 权限声明
    └── Entitlements.plist   # 企业签名配置
```

---

## ⚠️ 开发环境必须在 Mac 上

iOS 原生 Swift/SwiftUI 代码**必须在 macOS 上用 Xcode 编译**。
你在这台 Windows 上用 TRAE 写代码 → 用任意文件传输方式传到 Mac（AirDrop / Git / U 盘）→ 用 Xcode 打开运行。

---

## 第一步：创建 Xcode 工程（5 分钟）

1. Mac 上打开 **Xcode** → `File` → `New` → `Project`
2. 选择 **iOS / App**，点 Next
3. 填写：
   - **Product Name**: `VideoDeduplicator`
   - **Team**: 选你的企业开发者账号（或先选个人的，后面手动改）
   - **Bundle Identifier**: `com.yourcompany.videodedup`
   - **Interface**: **SwiftUI**
   - **Language**: **Swift**
   - Storage / Core Data / Testing: **都不勾**
4. 选择保存位置（比如 `~/Projects/VideoDeduplicator`），点 **Create**
5. Xcode 会自动生成一套模板文件，可以全部删掉

---

## 第二步：导入项目代码

把本仓库的 `VideoDeduplicator/` 目录下所有文件拖入 Xcode 工程的左侧导航面板：

1. 打开 Finder，找到下载的 `VideoDeduplicator/` 目录
2. **选中 `App`、`Models`、`Services`、`Views`、`Resources` 这 5 个文件夹**
3. 拖到 Xcode 左侧 `VideoDeduplicator` 蓝色项目图标的上面
4. 弹出对话框时：
   - ✅ 勾选 **Copy items if needed**
   - ✅ 勾选 **Create groups**
   - ✅ 勾选 **Add to targets: VideoDeduplicator**
5. 点 **Finish**

---

## 第三步：配置 Info.plist 和 Entitlements

Xcode 的自动生成里会自带一份默认 Info.plist，你需要**替换**成 `Resources/Info.plist`：

1. 左侧面板选中 `VideoDeduplicator` → 中间面板选中 `VideoDeduplicator` Target
2. **General** Tab → **Deployment Info** 设置：
   - **Minimum Deployments**: iOS 16.0（推荐用最新，SwiftUI 更顺滑）
3. **Info** Tab → 把里面所有 key-value 清空
4. 打开 `Resources/Info.plist`，**全选复制**内容，粘贴到 Xcode 里
5. 确认包含以下权限声明（App 首次运行时会弹授权弹窗）：
   - `NSPhotoLibraryUsageDescription`
   - `NSPhotoLibraryAddUsageDescription`
   - `NSDocumentsFolderUsageDescription`

### Entitlements 配置

1. 在 Xcode 里新建一个文件：`Command + N` → `Code Signing / Entitlements` → 命名为 `VideoDeduplicator.entitlements`
2. 打开后**全选删除默认内容**，把 `Resources/Entitlements.plist` 内容粘贴进去
3. Target → **Signing & Capabilities** Tab：
   - **Signing**: 选你的企业 Team
   - 勾选 **Automatically manage signing**
   - 在下方 **Build Settings** 里搜索 `CODE_SIGN_ENTITLEMENTS`，填入 `VideoDeduplicator/Resources/Entitlements.plist`

---

## 第四步：关闭不需要的 Build Phases

Xcode 生成项目时会自带一些不需要的配置：

1. Target → **Build Phases** Tab → **Compile Sources**：
   - 删掉 `VideoDeduplicatorApp.swift` 的旧模板版本（如果有的话）
2. 确认所有 Swift 源文件都在列表里
3. **Copy Bundle Resources**：删掉 `Assets.xcassets` 和 `Preview Content`（如果你暂时没做 App Icon）

---

## 第五步：编译运行

1. 选择目标：iOS 模拟器 iPhone 15 / 真机都行
2. `Command + R` 运行
3. 首次运行在真机上需要去 **设置 → 隐私与安全 → 开发者模式** 开启

---

## 第六步：企业签名打包（.ipa）

代码能跑通模拟器之后：

### 方式 A：Xcode Archive（最常用）
1. 真机连接 Mac，Xcode 选中真机
2. `Product` → `Archive`（或 `Command + Shift + B` 先 Build 验证）
3. Archive 完成后弹出 Organizer → 选 **Distribute App** → **Enterprise** → 一路 Next
4. 输出一个 `.ipa` 文件
5. 直接用你的企业签名工具（如 AltStore、EonHub、自架签名服务）重签分发

### 方式 B：手动用 xcodebuild 打包
```bash
# 在 Mac 终端执行
cd ~/Projects/VideoDeduplicator

# 1. Clean
xcodebuild clean -workspace VideoDeduplicator.xcworkspace -scheme VideoDeduplicator -configuration Release

# 2. Archive
xcodebuild archive \
  -scheme VideoDeduplicator \
  -configuration Release \
  -archivePath ~/Desktop/VD.archive \
  -destination 'generic/platform=iOS'

# 3. Export IPA
xcodebuild -exportArchive \
  -archivePath ~/Desktop/VD.archive \
  -exportPath ~/Desktop/VDExport \
  -exportOptionsPlist ExportOptions.plist
```

ExportOptions.plist 内容：
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>enterprise</string>
    <key>teamID</key>
    <string>你的企业TeamID</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>provisioningProfiles</key>
    <dict>
        <key>com.yourcompany.videodedup</key>
        <string>你的企业 Provisioning Profile UUID</string>
    </dict>
</dict>
</plist>
```

---

## 搬运场景使用指南

### 推荐工作流

```
1. 从海外平台下载一批视频素材
      ↓
2. 导入 VideoDeduplicator（扫相册 或 "文件"App 导入）
      ↓
3. App 自动：抽帧 → 算 pHash → 水印检测 → 去重分组
      ↓
4. 设置页开启 "无水印优先" 保留策略
      ↓
5. 结果页 → 一键清理（从相册删除重复）
      ↓
6. 导出 CSV 发布清单（含保留/删除状态、来源、时长等）
      ↓
7. 拿着干净的素材上国内平台（抖音/快手/小红书）
```

### 关键设置（搬运场景推荐）

| 参数 | 推荐值 | 原因 |
|------|--------|------|
| 相似度阈值 | **60-65%** | 海外搬运通常被二次加工（转码/压缩/加字幕），过严会漏判 |
| 采样帧数 | **10-12 帧/视频** | 太少容易误判，太多耗时且内存吃紧 |
| 采样策略 | **感知采样** | 自动跳过内容无变化的相邻帧，更鲁棒 |
| 保留策略 | **无水印优先** | 选到没平台水印的版本，省去去水印步骤 |
| 水印检测 | **打开** | 自动标记哪些是海外素材 |

### 去重算法原理

核心是 **感知哈希（Perceptual Hash / pHash）**：

```
视频 → 均匀/感知抽 N 帧 → 每帧：
    缩放到 32×32 灰度
    → 2D DCT 变换（取左上 8×8 低频系数）
    → 用系数均值生成 64 位哈希
→ 视频级相似度 = 所有帧两两匹配的平均相似度（允许帧序错乱）
```

优势：
- ✅ 对**缩放、压缩、轻微裁剪**鲁棒
- ✅ 对**加字幕、加平台水印**（边缘区域为主）有一定鲁棒
- ✅ 对**转场、混剪几秒**的情况仍能匹配核心内容
- ✅ 纯本地计算，无网络请求，无隐私风险

---

## 常见问题

**Q: 模拟器跑起来了，真机打开就闪退？**
A: 99% 是签名问题。检查企业 Developer 证书是否过期、Provisioning Profile 是否包含这台设备的 UDID、Entitlements 里的 Team ID 是否正确。

**Q: 扫描 100 个视频要多久？**
A: iPhone 15 上，每个视频抽 10 帧算哈希约 1-2 秒，100 个视频 ≈ 2 分钟。O(N²) 比对阶段取决于组数。

**Q: 为什么不直接把重复视频拼接到一起？**
A: iOS App 不能随意删除相册外的文件。当前设计是标记 + 用户手动删除 / 使用 `PHAssetChangeRequest` 从相册删除（需要用户确认弹窗）。

**Q: 水印检测准吗？**
A: 是启发式方法（检测角落高对比度区域），**足够用于快速筛选**（有/无），但精确识别哪个平台需要 CoreML 模型，有需要可以单独集成。

**Q: 会上传我的视频吗？**
A: **绝对不会**。所有计算（抽帧、哈希、比对）都在本机完成，不涉及任何网络请求。

---

## 后续扩展方向（可选）

- [ ] 集成 CoreML 水印检测模型 → 精确识别具体平台 + 水印位置
- [ ] 加视频预览编辑器 → 组内快速对比裁剪
- [ ] 搬运来源追踪（下载量/发布量统计）
- [ ] 跨设备 iCloud 同步去重结果
- [ ] 去水印功能（集成 ffmpeg / 视频修复 AI 模型）

---

**MIT License** · 仅供合法搬运整理使用，版权归素材原始作者所有。
