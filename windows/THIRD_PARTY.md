# Windows 版的第三方组件

[下载依赖源码与构建信息](https://github.com/linkjiang7/video-processing/releases/download/windows-v1.1.0/YingXia-ThirdParty-Sources.zip) · [查看版本清单](https://github.com/linkjiang7/video-processing/blob/all-v1.3.0-rc.1/windows/requirements.txt) · [映匣源码](https://github.com/linkjiang7/video-processing/tree/all-v1.3.0-rc.1/windows)

安装包中保留了各组件的许可和著作权信息，见 `第三方许可.zip`、`bin/LICENSE`、`bin/README.txt` 以及各组件自带的说明。下面的项目链接供查阅，处理文件时无需访问。

## FFmpeg

映匣使用独立进程调用 [FFmpeg](https://ffmpeg.org/) 的 `ffmpeg.exe` 和 `ffprobe.exe`。这两份文件直接取自 [Gyan 9.1 essentials x64](https://github.com/GyanD/codexffmpeg/releases/download/9.1/ffmpeg-9.1-essentials_build.zip)，未经修改。该构建使用 GNU GPL 第 3 版。原始 ZIP 的 SHA-256 为 `b9bbbb3acece000cbeec994f856649354e52c773807841e78908374b24d658fd`。

- 可查看 [FFmpeg 对应源码](https://github.com/FFmpeg/FFmpeg/tree/74e4393595cf2b5857f0da925c4e0dd74ea306e5) 和 [构建方说明与库列表](https://www.gyan.dev/ffmpeg/builds/)。
- 依赖源码包包含该提交的源码及编译参数。运行 `bin\ffmpeg.exe -buildconf` 可查看实际参数。外部库和硬件接口见 `bin/README.txt`。没有对 FFmpeg 应用补丁。
- 可在关闭程序后替换 `bin` 里的两个程序。编码器和滤镜支持取决于所用构建。源码打包脚本会严格校验本次发布使用的版本。

## 图片和实况

- [Pillow 13.0.0](https://github.com/python-pillow/Pillow/tree/13.0.0) 处理图像。随包许可包括所用图像库的声明。
- [pillow-heif 1.9.0](https://github.com/bigcat88/pillow_heif/tree/v1.9.0) 提供 HEIF 支持。其源码使用 BSD-3-Clause，作者在 `LICENSES_bundled.txt` 中将二进制轮子标为 GPLv2。依赖源码包中提供该版本及 [libheif 1.23.7](https://github.com/strukturag/libheif/tree/v1.23.7)、[libde265 1.1.3](https://github.com/strukturag/libde265/tree/v1.1.3)、[x265 4.3](https://github.com/Multicorewareinc/x265/tree/4.3) 的源码。前两者的库使用 LGPLv3，x265 使用 GPLv2。Windows 轮子还包括 MinGW-w64 运行时组件，许可说明随轮子提供。
- [piexif](https://github.com/hMatoba/Piexif) 用于写入实况照片的 JPEG 标识。

## 本地 AI 修补

- 使用 Roman Suvorov 等研发的 [LaMa](https://github.com/advimman/lama) 和经 Carve 转换、OpenCV 发布的 [ONNX 模型](https://huggingface.co/opencv/inpainting_lama/tree/aee6d22f0a13e5e35af1c9a1c3afd62841fc6f3f)。模型改动和 Apache 2.0 许可见第三方许可压缩包内的 LaMa-LICENSE.txt。构建脚本修改形状声明，保留原权重和算子。
- 通过 [ONNX Runtime](https://github.com/microsoft/onnxruntime) 的 CPU 后端推理，使用 [NumPy](https://numpy.org/) 处理像素。许可及第三方声明随程序保留。ONNX Python 包仅在准备模型时使用。

## 桌面运行环境

使用 [CPython 3.13.13](https://github.com/python/cpython/tree/v3.13.13)、[PyInstaller](https://github.com/pyinstaller/pyinstaller)、[pywebview](https://github.com/r0x0r/pywebview)、pythonnet、clr-loader、[proxy_tools](https://github.com/jtushman/proxy_tools/blob/master/LICENSE.txt)、Flask、Werkzeug 和 qrcode 等。具体版本见随包的 requirements.txt。PyInstaller 的许可及引导程序例外见 COPYING.txt。程序使用系统安装的 [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)，运行时本身未打包。
