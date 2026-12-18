# 从安卓、Windows 或离线网页导入 iPhone 实况

先在 iPhone 安装[映匣试用版](ios-install.md)。电脑上没有 Mac 也可以用 Windows 签名试装。已经装好映匣的 iPhone 无需为了导入样片重新安装。

[下载四组实况样片 ZIP](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-LivePhoto-Transfer.zip) · [离线预览和操作说明](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-LivePhoto-Guide.html) · [核对打包脚本](../scripts/package-live-samples.py)

<img src="live-transfer-qr.png" width="196" alt="使用 iPhone 扫码，从 GitHub 下载上方同一份实况样片 ZIP">

使用 iPhone 扫码可直接下载上方的 ZIP。二维码只指向公开的合成样片，不读取电脑或手机上的文件。

## 先用样片试一次

1. 在 iPhone 的「文件」中找到 `YingXia-LivePhoto-Transfer.zip`，轻点解压。
2. 打开映匣，进入「视频转实况」→「导入已有配对」→ **从「文件」导入**。
3. 在 `Android-横屏` 里同时选中 `android-landscape.jpg` 和 `android-landscape.mov`。每次只选同组两份文件，选择顺序不限。
4. 点「验证与预览」。长按画面，检查动态效果和方向。样片含测试音，试听前建议调低音量。
5. 点「保存到相册」。到「照片」里检查是否只增加了一张带实况标志的照片，并长按播放。

## 换成自己的视频

| 来源 | 如何取得一组实况文件 |
| --- | --- |
| 安卓手机 | 打开「视频转实况」，选片段和封面，点「制作实况」→「打包下载」，选好文件夹后保存 ZIP |
| 离线网页 | 制作后点「打包下载」，到浏览器的下载目录找到 ZIP |
| Windows 便携版 | 点「打开文件夹」，选择同一组 JPG 和 MOV，一起压缩为 ZIP |

用原文件方式把 ZIP 传至 iPhone，再按照上面第 1 至 5 步操作。传输私人素材时，请使用自己信任的方式，避免公开分享。原视频已经在 iPhone 上时，直接选择「从视频制作」更方便。

## 常见问题

- **相册里出现一张照片和一段视频。** 请在「文件」内解压，用映匣同时导入两份原件。分别把 JPG、MOV 存进相册会产生两个项目。
- **提示标识不一致或系统无法识别。** 确认两份文件来自同一次导出。重新命名无法修复缺失或不一致的配对信息。使用原 ZIP，避免聊天软件转码、修图或对实况封面执行「清除 EXIF」。
- **在 iQOO 相册看不到动态照片。** 此功能面向 iPhone 的实况导入流程。iQOO 相册能否将两份文件合并显示尚未验证。iPhone 动态锁屏也有独立限制。

## 样片规格

两组安卓样片使用 iQOO 13 上的映匣导出，另两组由 Windows 便携版导出。所有图像和声音均为合成测试素材。打包时保留原始字节。[查看模拟器保存与读回记录](../android/TESTS.md#从安卓导入-iphone)。

| 文件夹 | 尺寸 | 视频 | 封面时间 |
| --- | --- | --- | --- |
| Android-横屏、Windows-横屏 | 640 × 360 | 3 秒，90 帧 | 1.500 秒 |
| Android-竖屏、Windows-竖屏 | 360 × 640 | 2.5 秒，75 帧 | 约 1.267 秒 |

样片 ZIP 的 SHA-256 为 `c2435d58cc494a662c4efc9b4d1e5f0bf501e1f3532268479292d86ee099db61`。每份文件的校验值见压缩包内的 `SHA256SUMS.txt`。

如需自行打包，在仓库根目录执行 `python scripts/package-live-samples.py`，结果保存在 `build` 目录。可用 `python scripts/package-live-samples.py --check` 重新核对样片包与离线 HTML。脚本只使用 Python 标准库。
