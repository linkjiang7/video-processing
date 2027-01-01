# 映匣 · 单文件离线版

**[下载 AI 版网页](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Offline-AI.html)** · [下载精简网页](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Offline.html) · [版本说明与校验](https://github.com/linkjiang7/video-processing/releases/tag/all-v1.3.0-rc.2)

1.3.0 RC2 提供 17 项工具，包括[拍立得壁纸和图片加水印](../docs/studio.md)。用新版桌面 Chrome 或 Edge 打开完整的 HTML 文件，无需账号、本地服务器或联网。

| 版本 | 内容 |
| --- | --- |
| `YingXia-Offline-AI.html`（约 174 MiB） | 内置 LaMa 和 ONNX Runtime Web，图片与短视频去水印都可以打开「AI 自然修补」。首次推理要初始化模型 |
| `YingXia-Offline.html`（约 43 MiB） | 精简版只提供快速修补。适合内存较少的电脑 |

AI 网页会参考小选区周围重复出现的图案，帮助补齐砖缝、网孔等细节。用整框修补不透明照片时，尽量贴近水印边界，给周围纹理留出空间。可用[图解和对照样片](../docs/studio.md)查看效果。

安卓用户推荐使用[安装包](../android/)。APK 内嵌精简页面，通过本机接口使用随包提供的模型。旧版 [1.1.3 网页](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-Offline.html)仍可下载。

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

AI 版单张图片最多 2400 万像素，分散的区域可分批处理。AI 视频限 30 秒、900 帧以内，输出最长边为 1920 像素。建议先试 2 至 3 秒，运动复杂时每帧都可能重新推理，短片也可能需要几分钟。白字提取后可用「收窄 1」保护背景，或用「外扩 1」「外扩 2」补齐残留的白边。取消任务后可以缩小范围再试。

离线版使用设备内存处理文件。图片尺寸上限为 4800 万像素，单边上限为 32760 像素。实际可用范围受设备内存和浏览器限制。批量结果超过 300 MiB 时，请在详情中分别下载。大文件和长视频建议用 [Windows 版](../windows/)。

## 构建

在仓库根目录运行，使用 Node.js、npm 和 Python 3.10 或更新版本。首次安装依赖需要联网。请保留 `windows/app/web`，打包脚本直接读取其中的界面、样式和图标。

```powershell
npm ci --prefix portable --ignore-scripts --no-audit --no-fund
py -3.13 -X utf8 portable/bundle.py
```

输出 `portable/offline.html`，命令行打印文件长度和 SHA-256。依赖版本由 `package-lock.json` 固定，详见[第三方许可与源代码](THIRD_PARTY.md)。

如需构建 AI 版，用 Python 3.13 和 [Windows 依赖清单](../windows/requirements.txt) 中指定的 NumPy、ONNX 及 ONNX Runtime，在同一个仓库执行以下命令。首次构建会下载并校验固定版本的 OpenCV LaMa。只有构建 APK 才需要 `--android`。

```powershell
py -3.13 -m pip install numpy==2.5.5 onnx==1.24.0 onnxruntime==1.32.0
py -3.13 -X utf8 scripts/prepare-portable.py
py -3.13 -X utf8 scripts/prepare-portable.py --check
py -3.13 -X utf8 portable/bundle.py --ai
```

输出 `portable/offline-ai.html`。脚本会比对固定模型和原模型的推理结果，并检查转换后文件的 SHA-256。模型和最终 HTML 不提交到 Git。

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
& $python -X utf8 portable/neural_test.py
& $python -X utf8 portable/neural_video_test.py
& $python -X utf8 windows/test_repair_ui.py --offline
& $python -X utf8 windows/test_studio_ui.py --offline portable/offline.html
```

第一步生成合成素材。随后检查 27 组转换、原有 13 项离线界面操作、2 个去水印工具、29 个引擎产物，以及带旋转信息的 10 位 HEVC 竖屏视频。触屏测试覆盖纵向滚动、水平拖动、轻点与键盘，PNG 测试检查全部 8 种 EXIF 方向。界面测试在断网浏览器中记录网络请求，另行验证预览、下载和任务清理。

要增加运动斜纹、切镜和圆点穿过笔画的测试，请完整解压[自制样片](https://github.com/linkjiang7/video-processing/releases/download/all-v1.3.0-rc.2/YingXia-Studio-Samples.zip)，再运行下面的命令。将最后一个参数指向含有 `同帧对照.html` 的目录。

```powershell
& $python portable/neural_video_test.py .\build-video-qa .\portable\offline-ai.html "解压后的样片目录"
```

恢复测试检查无音轨视频、损坏图片、空文件、同名批量下载、取消排队和运行中的任务，以及重新处理。另在浏览器中模拟安卓保存窗口取消、写入失败和分块重试，不会连接手机。可在命令后附上下载的离线 HTML 路径，直接检查发布文件。
