# 映匣 · Windows 便携版

[下载 1.3.0 RC2 影像工具试用版 ZIP](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Windows-x64.zip) · [新版说明与校验](https://github.com/linkjiang7/video-processing/releases/tag/all-v1.3.0-rc.2)

1.3.0 支持[本机 AI 去水印、拍立得壁纸和图片加水印](../docs/studio.md)。在映匣电脑窗口打开 AI，手机局域网界面仍使用快速修补。RC2 支持收窄或外扩白字笔画。修补照片时，会在不透明的小选区周围搜索相同的图案，参考未被遮挡的线条来补齐砖缝、孔洞等纹理。处理视频中的小选区时，程序会在最近六帧搜索可能露出的真实背景，切镜或换位时重新计算。可用[同帧对照样片](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Studio-Samples.zip)比较新旧效果。下方旧版本下载保留原有 13 项工具。

**[下载 Windows x64 便携版](https://github.com/linkjiang7/video-processing/releases/download/windows-v1.1.0/YingXia-Windows-x64.zip)** · [下载离线使用说明](https://github.com/linkjiang7/video-processing/releases/download/windows-v1.1.0/YingXia-Windows-Guide.html) · [版本、校验值与源码](https://github.com/linkjiang7/video-processing/releases/tag/windows-v1.1.0)

Windows 10 / 11 x64，在本机处理视频、图片和音频。便携包包含 Python 运行环境和 FFmpeg。无需安装 Python、登录或购买服务。

1. 下载 `YingXia-Windows-x64.zip`，右键选「全部解压」，选择有写入权限的文件夹。
2. 打开解压后的「映匣」文件夹，双击 **映匣.exe**。请让 `_internal`、`bin`、`models` 和 EXE 保持在同一目录。
3. 选择工具，拖入素材或点击选择文件。导出结果默认放在程序旁的「导出」文件夹，重名自动编号。可在工具页更改位置。更新版本前请保留自己的导出文件。

程序未使用 Windows 发布者证书签名。请从本仓库下载，保留系统防护。可在 PowerShell 中运行 `Get-FileHash .\YingXia-Windows-x64.zip`，与[校验清单](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/SHA256SUMS.txt)对照。如启动时报缺少 WebView2，可查看[微软提供的运行时](https://developer.microsoft.com/microsoft-edge/webview2/)。

![映匣 Windows 工具箱首页](docs/home.png)

## 1.3.0 的 17 项工具

| 类别 | 支持内容 |
| --- | --- |
| 实况照片 | 视频截取最长 3 秒，选封面，可保留原声。生成配对的 JPG 和 MOV |
| 创作 | 拍立得壁纸、图片加水印。支持中文、日期印记和三种署名位置 |
| 修补 | 图片与视频均可用本机 AI，支持框选、提取白字并拖动分隔线比较。图片支持画笔和透明 PNG。视频可手动分段换位、保留原声或静音 |
| 图片 | 格式转换、按画质或 KB 压缩、清除 EXIF、横向或纵向拼接。可输出 JPG、PNG、WebP、HEIC、AVIF、BMP、TIFF、GIF |
| 视频 | 倒放、转 GIF、提取音频、镜像与旋转、0.25 至 4 倍变速、按画质或目标大小压缩 |
| 音频 | 格式转换、裁剪和淡入淡出。可输出 MP3、M4A、WAV、FLAC、AAC、OGG、Opus |

按 **Ctrl + K** 搜索工具。先试用「实况测试样片」里的 MOV，无需拿自己的照片做测试。制作完成后保留同名的两份文件。如果已经安装 [iPhone 版映匣](https://github.com/linkjiang7/video-processing/blob/main/docs/ios-install.md)，可将原件传到「文件」，在「视频转实况 → 导入已有配对」中同时选中两份文件。参见[四组实况样片和导入方法](https://github.com/linkjiang7/video-processing/blob/main/docs/live-transfer.md)。分别保存、二次压缩或清除封面的 EXIF 可能破坏配对。实体 iPhone 相册和锁屏效果仍待实测。

程序默认只在本机开放会话。选用「手机连接」后，手机与电脑之间通过局域网 HTTP 明文传输，请只在可信网络上使用，并保管好二维码和会话链接。先将结果下载到手机，再在电脑上断开连接。程序仅处理你选取的内容，清除 EXIF 无法遮挡画面里的隐私。

## 从源码构建

下列命令在 Windows PowerShell 的 `windows` 目录执行。使用 x64 CPython 3.13，发布环境为 3.13.13。安装依赖和首次下载模型和 FFmpeg 需要联网。

```powershell
py -3.13 -m venv .venv
$python = '.\.venv\Scripts\python.exe'
& $python -m pip install -r requirements.txt
& $python -X utf8 ..\scripts\prepare-repair.py windows
& $python -X utf8 build.py --download-ffmpeg
```

构建结果保存在新的 `dist-*` 子目录，包含「映匣」文件夹和 `YingXia-Windows-x64.zip`。使用仓库源码时请保留上一层 `YingXiaTests` 中的四份合成样片。[Windows 独立源码包](https://github.com/linkjiang7/video-processing/releases/download/windows-v1.1.0/YingXia-Windows-Source.zip)已将同一批样片放在 `samples` 中。

- 已下载 [Gyan 9.1 essentials ZIP](https://github.com/GyanD/codexffmpeg/releases/download/9.1/ffmpeg-9.1-essentials_build.zip) 时，可改用 `& $python -X utf8 build.py --ffmpeg-zip .\ffmpeg-9.1-essentials_build.zip`。也可将便携包的整个 `bin` 目录复制到此处后执行 `& $python -X utf8 build.py`。
- 只想运行源码时，执行 `& $python -X utf8 build.py --download-ffmpeg --prepare-only`，然后运行 `& $python -X utf8 app\main.py`。
- 构建脚本会核对固定的下载包与四个文件的 SHA-256。详见[第三方组件和源码](THIRD_PARTY.md)。

## 测试

先准备好上述 Python 环境和 `bin` 目录。按顺序运行，第一条会在 `test` 生成合成视频、测试音和含模拟定位的图片。界面测试使用本机 Chrome。最后一项创作测试还需要先[构建离线网页](../portable/)。要使用独立的实况标识检查，可将 ExifTool 13.68 和配套目录放在 `resources\exiftool-13.68_64`。

```powershell
& $python -X utf8 test_engine.py
& $python -X utf8 advanced_checks.py
& $python -X utf8 check_ui.py
& $python -X utf8 test_repair.py
& $python -X utf8 test_repair_ui.py --desktop
& $python -X utf8 test_ai.py
& $python -X utf8 test_ai_ui.py
& $python -X utf8 test_studio_ui.py --offline ..\portable\offline.html
$zip = Get-ChildItem -Path '.\dist-*\YingXia-Windows-x64.zip' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
& $python -X utf8 verify_package.py $zip.FullName
```

最后一条仅用于核对自己构建的包。它在含中文和空格的临时路径中解压，核对应用模块、界面文件和工具摘要，并从竖屏样片提取 MP3。界面测试在本机模拟桌面与手机访问，不会将服务开放到真实局域网。
