# 映匣 · 单文件离线版

[下载 1.3.0 影像工具试用版 HTML](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.1/YingXia-Offline.html) · [新版说明与校验](https://github.com/linkjiang7/video-processing/releases/tag/all-v1.3.0-rc.1)

1.3.0 提供 17 项工具，包括[拍立得壁纸和图片加水印](../docs/studio.md)。与安卓共用界面和处理代码，去水印提供快速修补。AI 修补请用 iOS 或 Windows 本机窗口。下方 1.1.3 下载链接保留原版。

[下载 YingXia-Offline.html](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-Offline.html) 后，用新版桌面 Chrome 或 Edge 打开。文件约 43 MiB，首次启动需要加载内嵌的解码器。无需账号、本地服务器或联网。安卓手机推荐使用[安装包](../android/)，内嵌的是同一份页面。

1. 点击工具，选择本机文件。长图拼接可调整顺序，视频转实况可选封面。
2. 调整参数，点页面下方的处理按钮。处理期间保持页面在前台。
3. 完成后点「下载结果」或「打包下载」。需要的文件请及时保存，刷新、关闭页面或清理记录会丢弃临时结果。

## 支持的操作

| 类别 | 工具 | 使用提示 |
| --- | --- | --- |
| 实况 | 视频转实况 | 选取最长 3 秒，下载 ZIP。解压后保留同名 JPG 和 MOV，按 [iPhone 实况指南](../docs/live-transfer.md) 一起导入 |
| 创作 | 拍立得壁纸、图片加水印 | 一至四张照片，配色和日期可选。图片署名支持平铺、字号和透明度。请点击「下载结果」保存 PNG |
| 修补 | 图片去水印、视频去水印 | 图片可用画笔或选框，视频可设定时间和手动换位。两者均可提取白字。导出副本后请及时下载 |
| 图片 | 格式转换、图片压缩、清除 EXIF、长图拼接 | 支持读取 HEIC，可输出 JPG、PNG、WebP、BMP、TIFF、GIF。清除标签不会遮盖画面中的私人信息 |
| 视频 | 倒放、转 GIF、提取音频、镜像旋转、变速、压缩 | 视频输出最长边不超过 1920 像素。部分源文件可能无法在浏览器直接预览 |
| 音频 | 格式转换、裁剪 | 可导出 MP3、M4A、AAC、OGG、Opus、FLAC、WAV，支持片段试听和淡入淡出 |

离线版使用设备内存处理文件。图片尺寸上限为 4800 万像素，单边上限为 32760 像素。实际可用范围受设备内存和浏览器限制。批量结果超过 300 MiB 时，请在详情中分别下载。大文件和长视频建议用 [Windows 版](../windows/)。

## 构建

在仓库根目录运行，使用 Node.js、npm 和 Python 3.10 或更新版本。首次安装依赖需要联网。请保留 `windows/app/web`，打包脚本直接读取其中的界面、样式和图标。

```powershell
npm ci --prefix portable --ignore-scripts --no-audit --no-fund
py -3.13 -X utf8 portable/bundle.py
```

输出 `portable/offline.html`，命令行打印文件长度和 SHA-256。依赖版本由 `package-lock.json` 固定，详见[第三方许可与源代码](THIRD_PARTY.md)。

## 复测

按 [Windows 构建说明](../windows/#测试) 准备虚拟环境、FFmpeg 和本机 Chrome。以下命令在仓库根目录依次执行。若要独立检查实况标识和静帧标记，请同时准备 Windows 说明中的 ExifTool。

```powershell
$python = '.\windows\.venv\Scripts\python.exe'
& $python -X utf8 windows/test_engine.py
& $python -X utf8 portable/worker_test.py
& $python -X utf8 portable/ui_test.py
& $python -X utf8 portable/verify.py
& $python -X utf8 portable/check_phone_video.py
& $python -X utf8 portable/touch_test.py
& $python -X utf8 portable/png_orientation_test.py
& $python -X utf8 portable/recovery_test.py
& $python -X utf8 portable/repair_test.py
& $python -X utf8 windows/test_repair_ui.py --offline
& $python -X utf8 windows/test_studio_ui.py --offline portable/offline.html
```

第一步生成合成素材。随后检查 27 组转换、原有 13 项离线界面操作、2 个去水印工具、29 个引擎产物，以及带旋转信息的 10 位 HEVC 竖屏视频。触屏测试覆盖纵向滚动、水平拖动、轻点与键盘，PNG 测试检查全部 8 种 EXIF 方向。界面测试在断网浏览器中记录网络请求，另行验证预览、下载和任务清理。

恢复测试检查无音轨视频、损坏图片、空文件、同名批量下载、取消排队和运行中的任务，以及重新处理。另在浏览器中模拟安卓保存窗口取消、写入失败和分块重试，不会连接手机。可在命令后附上下载的离线 HTML 路径，直接检查发布文件。
