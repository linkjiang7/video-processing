# 在 iPhone 上试用映匣

**[1.3.0 RC2 AI 修补试装包](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-iOS-unsigned.ipa)** 可在 Windows 上使用和旧版相同的签名流程。安装时选择下载的新版 IPA。沿用试装标识 com.linkjiang7.yingxia.trial，更新前请先保存需要的导出结果。[查看新版本校验文件](https://github.com/linkjiang7/video-processing/releases/tag/all-v1.3.0-rc.2)。

新版是 1.3.0 RC2（134），支持[本机 AI 去水印、拍立得壁纸和图片加水印](studio.md)。请保留旧版，使用相同的试装账户与签名团队。只更新同一应用，若提示撤销其他证书或卸载，请先取消。

如果要从源码复现，使用已通过验收的构建原件运行以下命令。脚本核对标识、资源和权限声明，只更改试装标识，不会签名，不会覆盖原文件。

```console
python3 scripts/package-ios-trial.py YingXia-unsigned.ipa YingXia-iOS-unsigned.ipa
```

## 原有 1.0.0 试装版

从[项目发布页](https://github.com/linkjiang7/video-processing/releases/tag/v1.0.0-beta.1)下载 **YingXia-Test.ipa**。这是给自己的设备测试用的未签名文件，直接在手机上轻点不会安装。映匣本身无需登录，照片、音频和视频都在本机处理。

| 文件 | 用途 |
| --- | --- |
| `YingXia-Test.ipa` | 试装包。需要签名后安装到 iPhone 或 iPad |
| `YingXia-Test-SDK26.5.ipa` | 同一份源码，用 iOS 26.5 SDK 构建的备用包。两份 IPA 选一份即可 |
| `YingXia-Guide.html` | 离线中文指南，含操作步骤、模拟器截图和可下载的样片。用浏览器打开 |
| `YingXia-LivePhoto-Samples.zip` | 横屏和竖屏两组合成实况样片，每组各含一个 JPG 和一个 MOV |
| `YingXia-Checks.md` | 构建来源、模拟器测试结果与验证范围 |
| `SHA256SUMS.txt` | 核对下载文件和发布版本是否一致 |
| GitHub 的 Source code | Xcode 工程源码，适合自行构建 |

## 使用 Windows 和数据线

**选设备前先确认是否接受无线调试。** 在 iloader 2.4.5 中，[选择设备会启动配对](https://github.com/nab138/iloader/blob/v2.4.5/src-tauri/src/device.rs#L121-L158)。即使使用 USB，工具建立受信任的 iPhone 会话后也会[请求开启无线调试](https://github.com/nab138/iloader/blob/v2.4.5/src-tauri/src/pairing.rs#L72-L107)。如果只想检查 USB 连接，请先使用 iTunes 或 Apple 设备，暂时不要在 iloader 中选中手机。

1. 在电脑上下载试装包和校验文件。用 PowerShell 执行 `Get-FileHash`，后面加空格并拖入 IPA 文件，再按回车。确认显示的 SHA-256 和校验文件中同名一行一致。请保留 `.ipa` 扩展名。
2. 按[设备连接说明](https://support.apple.com/zh-cn/108643)准备 iTunes 或 Apple 设备。用支持传输数据的线连接并解锁 iPhone。受信任的电脑可以访问设备上的部分内容，请先阅读[信任电脑的含义](https://support.apple.com/zh-cn/109054)。
3. 如果选择第三方签名，请自行核对 [iloader 项目和发布文件](https://github.com/nab138/iloader/releases)。其 Windows 2.4.5 版安装程序没有 Windows 发布者签名。校验值可以核对文件一致性，无法保证软件安全。不要关闭系统防护。
4. 在 iloader 里选择当前连接的 iPhone。要使用简体中文，打开 **Settings → Language → Simplified Chinese（简体中文）**。仅在你信任该工具时亲自登录测试用 Apple 账户并完成双重认证，不必退出手机上的 iCloud。可以不勾选「保存凭据」。
5. 点 **导入 IPA（Import IPA）**，选中 1.3.0 的 `YingXia-iOS-unsigned.ipa`。等待签名和安装完成。无需安装其他手机应用，也无需导出或分享配对文件。
6. 如果手机提示开发者未受信任，在「设置 → 通用 → VPN 与设备管理」只核对并信任自己用于签名的账户。如果系统要求开启[开发者模式](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)，请先查看安全提示，再决定是否开启，按系统提示重启并确认。

**如果提示撤销已有证书，请先取消。** 其他应用可能仍在使用这些证书。不要向他人发送密码、验证码、证书或配对文件。

### 怎样续签

[Apple 免费个人团队的描述文件有效期为 7 天](https://developer.apple.com/cn/help/account/basics/about-your-developer-account/)。建议在签名后的第 6 天续签。使用其他团队时以实际描述文件的有效期为准。

1. 先把需要保留的成品存到相册或「文件」。保留手机上的映匣。
2. 用数据线重新连接并解锁手机，在 iloader 里选择同一台设备和上次签名时用的 Apple 账户。
3. 再点一次「导入 IPA」，选择与当前版本匹配的 IPA（1.3.0 为 `YingXia-iOS-unsigned.ipa`），等签名、安装完成后打开映匣核对。「刷新设备」只更新设备列表。
4. 若已过期打不开，仍可按上面的步骤重新签名。出现证书冲突时先停止，不要随意撤销证书或卸载应用。

## 使用 Mac 和 Xcode

下载源码并解压，打开 `YingXia.xcodeproj`，选择方案 `YingXia`。在 Signing & Capabilities 选自己的 Team，保留自动管理签名。为自己的试装版选择一个独立、可用的 Bundle Identifier，选择连接的 iPhone 后按 ⌘R。也可以选择 iPhone 模拟器运行。[Apple 真机与模拟器运行说明](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

## 第一次试用

1. 进入「视频转实况」，选一段有声音的视频，截取 0.5 至 3 秒，选定封面后点「开始处理」。
2. 长按预览，点「保存到相册」。允许添加照片即可。进入系统「照片」，检查只新增一张实况、封面符合选择、长按能播放、原视频还在。
3. 试用配对导入时，在「文件」中解压样片 ZIP。进入「导入已有配对」，从同一组一次选入 JPG 和 MOV，验证预览后再保存。[安卓与 Windows 样片及导入步骤](live-transfer.md)包含四组可供测试的文件。系统相册识别和动态锁屏壁纸有各自的要求。

## 常见问题

**能看见设备名称，选择时却报配对错误。** 能读取机型和系统版本，只能说明 USB 通道可用。先解锁手机，停留在主屏幕，重新接入 USB，在 iTunes 或 Apple 设备中确认能正常打开手机详情页。如果电脑尚未获得信任，按 [Apple 的信任提示说明](https://support.apple.com/zh-cn/109054)处理。

如果报错为 `failed to parse raw pairing file from bytes`，说明工具无法解析已有的配对记录。例如，iloader 2.4.5 使用的[配对库要求提供 WiFiMACAddress 字段](https://docs.rs/idevice/0.1.68/src/idevice/pairing_file.rs.html#66-82)。只凭这条通用错误无法确定缺少哪个字段。此时还没开始签名，换 IPA 或反复登录 Apple 账户无助于排查。不要自行填写地址、清空整台电脑的配对目录或因此降级系统。需要求助时，只提供去掉个人信息的错误文字和软件版本，不要上传完整日志或配对文件。

**几天后应用无法打开。** [Apple 免费个人团队的描述文件有效期为 7 天](https://developer.apple.com/cn/help/account/basics/about-your-developer-account/)。到期后用同一账户、同一份包重新签名并安装。需要保留的结果应先存到相册或「文件」。

**以后想正式发布。** 试装包使用独立标识 `com.linkjiang7.yingxia.trial`。正式分发需要从源码使用自己的开发者团队重新构建和签名，再通过 [App Store Connect](https://developer.apple.com/cn/help/app-store-connect/manage-builds/upload-builds/) 上传。试装版的临时结果不会自动迁移。
