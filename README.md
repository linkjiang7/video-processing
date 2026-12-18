# 视频处理

**映匣** 是一款面向 iPhone 和 iPad 的中文媒体工具箱。选取素材、预览、处理，再决定是否保存到相册或「文件」。所有媒体处理都在本机完成。

**[下载 iPhone 试装包](https://github.com/linkjiang7/video-processing/releases/download/v1.0.0-beta.1/YingXia-Test.ipa)**　·　[Windows 安装与续签](docs/ios-install.md)　·　[全部下载和验收记录](https://github.com/linkjiang7/video-processing/releases/tag/v1.0.0-beta.1)

试装版需要自行签名，直接在 iPhone 上点开 IPA 无法安装。最低部署版本为 iOS 17。要先看看怎么用，可以下载[离线中文指南](https://github.com/linkjiang7/video-processing/releases/download/v1.0.0-beta.1/YingXia-Guide.html)，其中有模拟器截图和两组实况样片。

<p align="center"><img src="YingXia/Assets.xcassets/Landscape.imageset/scene.png" width="390" alt="映匣实况照片插画"></p>

## 13 项工具

| 类别 | 工具 | 导出与设置 |
| --- | --- | --- |
| 实况 | 视频转实况 | 截取 0.5 至 3 秒，选封面，可保留声音。支持重新导入已配对的 JPG 和 MOV |
| 图片 | 格式转换、压缩、清除 EXIF、长图拼接 | JPG、PNG、HEIC、TIFF，按画质或 KB 压缩，横竖拼接、调序、间距与透明背景 |
| 视频 | 倒放、转 GIF、提取音频、镜像与旋转、变速、压缩 | 分段倒放画面和声音，0.25 至 4 倍变速，选择音调、静音、分辨率与目标体积 |
| 音频 | 格式转换、裁剪 | M4A、WAV、CAF、AIFF，支持片段试听和首尾淡入淡出 |

## 制作和导入实况

1. 打开「视频转实况」，选择「从视频制作」。从相册或「文件」选择一段视频。
2. 调整开始、结束和封面时间，选择是否静音，点「开始处理」。
3. 在结果页长按预览，点「保存到相册」。应用会把封面和配对视频一起写入相册。选择「保存到文件」则会导出两个文件。
4. 要导入电脑端生成的配对，先在「文件」解压实况 ZIP。进入「导入已有配对」，同时选中同一组 JPG 和 MOV。系统识别完成后再保存到相册。

想试用配对导入时，可以从源码的 [YingXiaTests](YingXiaTests) 目录中选择同名的两份文件。横屏用 `desktop-landscape`，竖屏用 `desktop-portrait`。这两组实况是电脑端用测试图案和提示音制作的，只随测试包分发，正式应用不含样片。

首次存入相册时，映匣只请求添加照片的权限。选择相册内容使用系统选择器。素材在 iCloud 上时，系统可能需要先下载原件。应用没有自建服务器、统计 SDK 或账户系统。清除 EXIF 只能处理元数据，画面中的文字、人脸等仍然可见。

## 运行和测试

使用 macOS 和 Xcode 27.3 或更新版本打开 `YingXia.xcodeproj`，选中 `YingXia` 方案和 iOS 27.3 模拟器，按 ⌘R 运行，按 ⌘U 测试。最低部署版本保留 iOS 17。工程只用 Apple 系统框架。真机调试需要在 Signing & Capabilities 中选择自己的 Team，必要时更换 Bundle Identifier。

```sh
# 在安装 Swift 的 macOS 或 Linux 上验证参数、时间轴与视频码率
bash scripts/verify-core.sh
# 在安装 Xcode 和 iPhone 模拟器的 Mac 上运行 XCTest 与未签名设备构建
bash scripts/verify-ios.sh
```

[GitHub Actions](https://github.com/linkjiang7/video-processing/actions/workflows/ios.yml) 提供手动触发的「iOS 验收」。默认选择 `xcode-27` 和 iOS 27.3，另可指定 27.2 或 27.4。临时 Mac 缺少对应运行时时，会通过 Xcode 尝试向 Apple 下载。版本不可用时会明确报错。测试结束时会核对实际的模拟器系统版本。工作流使用合成视频、图片和声音，生成测试报告、模拟器截图及 `YingXia-unsigned.ipa`。该 IPA 未经签名，不能直接安装。工程不含任何开发者证书和描述文件。

验收脚本会按源码逐项核对测试记录。仅当模拟器不支持 HEIC 编码时，允许跳过对应的设备能力测试。选择 27.4 时优先寻找匹配的 Xcode，包括预装的测试版。若 Apple 未向当前 Xcode 提供对应的 [模拟器运行时](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components)，该版本仍待验证。

只有 GitHub 托管运行器的临时模拟器测试包会请求读取测试相册。界面测试处理系统授权弹窗，用合成素材生成实况并保存，检查相册只新增一个项目，确认照片和配对视频都在，再通过 PhotoKit 读回实况。正式包的验证会拒绝额外的相册读取权限。其他界面测试会逐个打开工具，检查文件与相册入口，并切换实况导入模式。

## 使用边界

- 「本次导出」为临时记录，重新启动会清理。请先保存要保留的结果。处理中保持应用在前台。
- 图片重绘限制为 2500 万像素，长图一次最多 30 张。动图转静图只取首帧，HEIC 编码需设备支持。
- GIF 最多 60 秒、600 帧，解码后累计不超过一亿像素。视频输出为 SDR H.264，最长边不超过 3840 像素，最高 60 帧/秒。小文件重新编码可能增大。
- 音频最多输出双声道，单声道 AAC 码率上限为 128 kbps。视频体积按 1 MB 等于 1,000,000 字节计算，图片按 1 KB 等于 1024 字节计算。
- 实况的相册识别和播放需要在 iPhone 上验收。实况锁屏壁纸另有系统限制，不承诺壁纸效果。参阅 [Apple 的实况照片资源说明](https://developer.apple.com/documentation/avfoundation/capturing-and-saving-live-photos)。
