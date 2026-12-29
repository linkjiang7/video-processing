# 映匣 · 安卓离线版 1.3.0 试用版

**[下载 1.3.0 安卓影像工具 APK](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.1/YingXia-Android.apk)** · [新版说明与校验](https://github.com/linkjiang7/video-processing/releases/tag/all-v1.3.0-rc.1)

共 17 项工具，新增[拍立得壁纸和图片加水印](../docs/studio.md)。[图片和视频去水印](../docs/repair.md)提供快速修补、提取白字和撤销。图片可用画笔，视频可手动分段换位。AI 自然修补请使用 iOS 或 Windows 本机窗口。

Android 14 模拟器已用同一证书从 1.2.0 覆盖安装，实测系统文件选择器导入四张图、导出 1440 × 3120 壁纸和 800 × 560 平铺文字水印，并从下载目录读回。新版尚未在 iQOO 13 真机复测。

下方二维码和真机测试对应旧版 1.1.3。

**[下载 APK](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-Android.apk)**　·　[查看真机测试结果](TESTS.md)　·　[下载六份合成素材](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-Android-Samples.zip)

<img src="../docs/android-download.png" width="196" alt="扫描此二维码，从本项目 GitHub 发布页直接下载 APK">

## 在 iQOO 或其他安卓手机上安装

1. 用手机浏览器下载 APK，或用电脑把它复制到手机的 Download 文件夹。扫描上方二维码也会指向同一个 GitHub 文件。
2. 在「文件管理」中找到下载的 `YingXia-Android.apk`，确认来源和应用名「映匣」。按系统提示选择是否安装。系统阻止时先检查来源和校验值，保留系统防护。
3. 打开映匣，进入一个工具，点「选择文件」。部分 iQOO 系统在文件右侧显示「打开」用来预览，选中素材请点文件名，再点「完成」。
4. 调整参数并开始处理，在结果区点「下载结果」或「打包下载」。选择目标文件夹并点「保存」。任务记录只在当前会话中保留，退出前先把需要的结果保存好。

正常安装和使用无需打开 USB 调试、登录账号或定期续签。后续更新请使用同一签名的 APK，遇到签名冲突时先核对来源。应用最低要求 Android 8，依赖支持 WebAssembly 和离屏画布的较新系统 WebView。若首页提示无法启动，请通过手机的系统更新渠道检查 WebView。

## 视频转实况

选择一段视频，设定最长 3 秒的片段并选好封面，点「制作实况」。完成后可以预览，点「打包下载」得到 ZIP。将 ZIP 原样传到 iPhone 的「文件」并解压，在 iPhone 版映匣中选择「导入已有配对」，同时选中配套的 JPG 和 MOV，点「验证与预览」后保存。可先用 [iQOO 13 导出的横屏和竖屏样片](../docs/live-transfer.md)试一次。

配对文件以 iPhone 实况照片为目标，暂未验证 iQOO 相册是否会将配对文件直接识别成一张动态照片。请保留两份文件和原始文件名，也不要清除实况封面的 EXIF。试用版的其他 14 项工具与[单文件离线版](../portable/)共用处理代码。

## 文件与权限

APK 未申请联网和全盘存储权限。通过系统文档选择器打开选定的文件，并将结果写入用户选择的新文件。处理大文件时请保持应用在前台。系统回收处理进程会中止任务。

| 核对项 | 值 |
| --- | --- |
| 应用标识 | `cn.yingxia.offline` |
| 试用版 | 1.3.0（10300） |
| 试用版 APK SHA-256 | `4abeb0fdcf691d1e79158260e1b3ae5d24e5c22af1812f4869d8553f18d47d4d` |
| 旧版 | 1.1.3（10103） |
| 旧版 APK SHA-256 | `3340f3f953b5c612a3973a2f9fdc917a8ce6db22d7cd287c926fcc881aebe4d8` |
| 签名证书 SHA-256 | `5daae96e3409b5d2d197b05255b678b2cf20652765710591f304ecfc43c732c2` |

## 从源码构建

先按[网页构建说明](../portable/#构建)生成 `portable/offline.html`。在 Windows 上使用 PowerShell 7 和 JDK 17，按下表准备工具目录。下例以仓库根目录下的 `toolchain` 为例。

| 目录 | 内容 |
| --- | --- |
| `toolchain/jdk/bin` | JDK 的 java、javac、jar、keytool |
| `toolchain/android-15` | Android SDK Build Tools 35.0.0，含 aapt、aapt2、zipalign、core-lambda-stubs.jar 与 lib 子目录 |
| `toolchain/android-35/android.jar` | Android SDK Platform 35 |

```powershell
pwsh -NoProfile -File .\android\build.ps1 -ToolRoot .\toolchain
```

构建结果为 `apk-build/yingxia.apk`，脚本会核对签名、包名和声明权限。第一次构建会在本机 `signing` 目录生成自己的签名密钥及由 Windows 保护的密码。已有密钥目录可通过 `-SigningDir` 指定，需要同时包含 `yingxia.p12` 和 `pass.dpapi`，后者依赖原 Windows 身份和环境。妥善保管签名资料，不要上传到仓库。自行生成的签名与公开安装包不同，做独立开发时建议使用单独的测试设备或修改包名和 Java 包声明。

[第三方组件、源码与许可](../portable/THIRD_PARTY.md)
