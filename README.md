# 视频处理

**映匣** 是一款中文媒体工具箱，提供安卓、Windows、iPhone / iPad 和单文件网页四种版本。1.3.0 试用版共 17 项工具，包含拍立得壁纸和图片加水印。iPhone、iPad、Windows 本机窗口、安卓 APK 和单文件 AI 网页都能在本机修补图片与视频。素材在本机处理。Windows 版还可以手动开启手机局域网连接。

## 影像工具试用版 1.3.0 RC2

**[Windows 便携版](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Windows-x64.zip) · [安卓 APK](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Android.apk) · [iPhone 未签名 IPA](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-iOS-unsigned.ipa) · [离线 AI 网页](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Offline-AI.html) · [精简网页](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Offline.html)**

[下载试用样片和成品](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Studio-Samples.zip) · [版本说明与校验文件](https://github.com/linkjiang7/video-processing/releases/tag/all-v1.3.0-rc.2) · [试用版验收记录](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Checks.md)

[查看新功能和处理步骤](docs/studio.md) · [下载离线使用指南](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Guide.html) · [上一个试用版 RC1](https://github.com/linkjiang7/video-processing/releases/tag/all-v1.3.0-rc.1)

| 想做什么 | 在映匣里怎么做 |
| --- | --- |
| 去掉画面中的白字 | 框紧文字，点「提取白字」。检查绿色选区后选择「AI 自然修补」或快速模式。漏掉白边可试「外扩 1」，误选可试「收窄 1」 |
| 拼一张锁屏壁纸 | 选 1 至 4 张图，调相纸、背景、配字和日期。手机外框和时钟仅用于预览 |
| 加上自己的署名 | 打开「图片加水印」，输入文字，选右下角、全屏平铺或底部居中，再调字号、颜色和不透明度 |

<p align="center">
  <img src="docs/studio-ai.png" alt="图片去水印" width="27%">
  <img src="docs/studio-wall.png" alt="拍立得壁纸" width="27%">
  <img src="docs/studio-mark.png" alt="图片加水印" width="27%">
</p>

安卓和 AI 网页版建议先试 2 至 3 秒的短片。AI 处理上限为 2400 万像素的图片或 30 秒、900 帧以内的视频，修补范围过大时需要缩小选区。精简网页和 Windows 手机连接保留快速模式。

先解压示例包，打开 `同帧对照.html`，在「图片」中选「金属网孔」，左侧切换「上一版 AI」，放大看纹理。再到「视频」中选「斜纹与切镜」，拖动分界线比较新旧 AI 在切镜前后的画面。试着在「图片去水印」打开 `对照/photo-input.png`，框住小字后点「提取白字」。确认绿色没有覆盖想保留的背景，再点「前后对比」或 iPhone 的「修补预览」。图片也可用画笔涂抹。

如果视频里的角标改变了位置，在换位的第一帧点「从当前帧换位置」。每段的位置、时间和白字范围可以分别调整。支持撤销和重做。复杂纹理可能留痕，持续移动的角标需要手动分段。请仅处理自有或获授权的素材。

[查看去水印步骤、样片位置与复测方法](docs/repair.md)

## 原有稳定版下载

以下链接保留 13 项工具的原版，未包含去水印。

| 平台 | 下载 | 使用说明 |
| --- | --- | --- |
| 安卓手机 · Android 8 起 | **[下载安卓版 APK](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-Android.apk)** | [iQOO 安装与保存](android/) · [扫码下载](docs/android-download.png) · [真机测试](android/TESTS.md) |
| Windows 10 / 11 x64 | **[下载 Windows 便携版 ZIP](https://github.com/linkjiang7/video-processing/releases/download/windows-v1.1.0/YingXia-Windows-x64.zip)** | [解压运行与源码构建](windows/) · [Windows 发布页](https://github.com/linkjiang7/video-processing/releases/tag/windows-v1.1.0) |
| iPhone / iPad · iOS 17 起 | **[下载 iPhone 试装包](https://github.com/linkjiang7/video-processing/releases/download/v1.0.0-beta.1/YingXia-Test.ipa)** | [用 Windows 签名与续签](docs/ios-install.md) · [iOS 发布页](https://github.com/linkjiang7/video-processing/releases/tag/v1.0.0-beta.1) |
| 离线网页 · Chrome 或 Edge | **[下载单文件 HTML](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-Offline.html)** | [使用与重新打包](portable/) · [离线组件许可](portable/THIRD_PARTY.md) |

[下载四端合集 ZIP](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-All.zip) · [发布说明与源码](https://github.com/linkjiang7/video-processing/releases/tag/all-v1.1.3) · [SHA-256 清单](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/SHA256SUMS.txt)

**在安卓手机上使用**　打开下载的 APK，核对「映匣」后安装。用手机的系统文件选择器添加素材。完成后点「下载结果」或「打包下载」，再选保存位置。实况会导出供 iPhone 导入的 JPG 与 MOV 配对文件。需要试用时可[下载合成测试素材](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-Android-Samples.zip)。

**在电脑上使用**　将 ZIP 全部解压到可写目录，打开「映匣」文件夹并双击 `映匣.exe`。保留同目录的 `bin` 和 `_internal`。结果默认另存到「导出」。程序未使用 Windows 发布者证书签名，可对照[校验清单](https://github.com/linkjiang7/video-processing/releases/download/windows-v1.1.0/SHA256SUMS.txt)检查下载文件。

[查看 Windows 界面和格式清单](windows/) · [下载离线中文说明和样片](https://github.com/linkjiang7/video-processing/releases/download/windows-v1.1.0/YingXia-Windows-Guide.html) · [第三方组件与 FFmpeg 源码](windows/THIRD_PARTY.md)

**在 iPhone 上使用**　试装版需要自行签名，直接在手机上点开 IPA 无法安装。可以先下载 [iOS 离线中文指南](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-iPhone-Guide.html)查看截图和实况样片。如已在安卓或电脑上生成实况，请按照[跨设备导入步骤](docs/live-transfer.md)一起导入 JPG 和 MOV。

<p align="center"><img src="windows/docs/home.png" width="820" alt="映匣 Windows 版首页，包含实况照片、图片、视频与音频工具"></p>

## iPhone 与 iPad 试用版的 17 项工具

四种版本支持的输出格式有所不同。例如 Windows 支持将音频导出为 MP3，iPhone 与 iPad 版支持以下格式。

| 类别 | 工具 | 导出与设置 |
| --- | --- | --- |
| 实况 | 视频转实况 | 截取 0.5 至 3 秒，选封面，可保留声音。支持重新导入已配对的 JPG 和 MOV |
| 创作 | 拍立得壁纸、图片加水印 | 单图或拼贴，四种相纸、三种背景。支持文字署名、平铺和透明度设置，输出 PNG |
| 修补 | 图片去水印、视频去水印 | 均支持本机 AI、整框修补和提取白字。图片可用画笔，导出 PNG 或 JPG。视频支持按时间分段换位，导出 MP4，可保留声音 |
| 图片 | 格式转换、压缩、清除 EXIF、长图拼接 | JPG、PNG、HEIC、TIFF，按画质或 KB 压缩，横竖拼接、调序、间距与透明背景 |
| 视频 | 倒放、转 GIF、提取音频、镜像与旋转、变速、压缩 | 分段倒放画面和声音，0.25 至 4 倍变速，选择音调、静音、分辨率与目标体积 |
| 音频 | 格式转换、裁剪 | M4A、WAV、CAF、AIFF，支持片段试听和首尾淡入淡出 |

## 在 iPhone 上制作和导入实况

1. 打开「视频转实况」，选择「从视频制作」。从相册或「文件」选择一段视频。
2. 调整开始、结束和封面时间，选择是否静音，点「开始处理」。
3. 在结果页长按预览，点「保存到相册」。应用会把封面和配对视频一起写入相册。选择「保存到文件」则会导出两个文件。
4. 导入安卓、Windows 或网页生成的配对时，先在「文件」解压实况 ZIP。进入「导入已有配对」，同时选中同一组 JPG 和 MOV。点「验证与预览」，再保存到相册。

[下载四组实况样片 ZIP](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-LivePhoto-Transfer.zip) · [导入步骤和常见问题](docs/live-transfer.md)。每组包含同名 JPG 和 MOV，由 iQOO 13 或 Windows 使用合成测试图和提示音生成。正式应用不含样片。

首次存入相册时，映匣只请求添加照片的权限。选择相册内容使用系统选择器。素材在 iCloud 上时，系统可能需要先下载原件。应用没有自建服务器、统计 SDK 或账户系统。清除 EXIF 只能处理元数据，画面中的文字、人脸等仍然可见。

## iOS 运行和测试

在 Mac 上先从仓库根目录运行 `python3 scripts/prepare-repair.py ios` 下载并核验固定版本的 Core ML 模型。用 Xcode 打开 `YingXia.xcodeproj`，选择 `YingXia` 方案和可用的 iPhone 模拟器，按 ⌘R 运行，按 ⌘U 测试。最低部署版本为 iOS 17。模型编入安装包，运行时无需下载。真机调试需要在 Signing & Capabilities 中选择自己的 Team，必要时更换 Bundle Identifier。

```sh
# 在安装 Swift 的 macOS 或 Linux 上验证参数、时间轴与视频码率
bash scripts/verify-core.sh
# 在安装 Xcode 和 iPhone 模拟器的 Mac 上运行 XCTest 与未签名设备构建
bash scripts/verify-ios.sh
```

[GitHub Actions](https://github.com/linkjiang7/video-processing/actions/workflows/ios.yml) 提供手动触发的「iOS 验收」。默认选择 `xcode-27` 和 iOS 27.3，另可指定 27.2 或 27.4。选择 `macos-26` 或 `macos-26-intel` 可使用该环境预装的 Xcode 和模拟器。指定 27 系列且临时 Mac 缺少对应运行时时，会通过 Xcode 尝试向 Apple 下载。版本不可用时会明确报错。测试结束时会核对实际的模拟器系统版本。工作流使用合成视频、图片和声音，生成测试报告、模拟器截图及 `YingXia-unsigned.ipa`。该 IPA 未经签名，不能直接安装。工程不含任何开发者证书和描述文件。

验收脚本会按源码逐项核对测试记录。仅当模拟器不支持 HEIC 编码时，允许跳过对应的设备能力测试。选择 27.4 时优先寻找匹配的 Xcode，包括预装的测试版。若 Apple 未向当前 Xcode 提供对应的 [模拟器运行时](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components)，该版本仍待验证。

只有 GitHub 托管运行器的临时模拟器测试包会请求读取测试相册。测试先用合成视频制作一张实况，再分别导入安卓和 Windows 的横屏、竖屏样片。每次保存后检查相册只新增一个实况项目，确认照片和配对视频都在，再用 PhotoKit 读回。发布包检查会拒绝额外的相册读取权限和样片。其他界面测试会逐个打开工具，检查文件与相册入口，并切换实况导入模式。

## iOS 使用边界

- 「本次导出」为临时记录，重新启动会清理。请先保存要保留的结果。处理中保持应用在前台。
- 图片重绘限制为 2500 万像素，长图一次最多 30 张。动图转静图只取首帧，HEIC 编码需设备支持。
- GIF 最多 60 秒、600 帧，解码后累计不超过一亿像素。视频输出为 SDR H.264，最长边不超过 3840 像素，最高 60 帧/秒。小文件重新编码可能增大。
- 音频最多输出双声道，单声道 AAC 码率上限为 128 kbps。视频体积按 1 MB 等于 1,000,000 字节计算，图片按 1 KB 等于 1024 字节计算。
- 实况的相册识别和播放需要在 iPhone 上验收。实况锁屏壁纸另有系统限制，不承诺壁纸效果。参阅 [Apple 的实况照片资源说明](https://developer.apple.com/documentation/avfoundation/capturing-and-saving-live-photos)。
