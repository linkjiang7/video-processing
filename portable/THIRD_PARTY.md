# 安卓与离线网页使用的组件

两种版本共用同一份 HTML。使用 [锁定清单](package-lock.json) 中的三份 npm 包，打包时嵌入浏览器脚本和 WebAssembly。上游保留各自的版权和许可声明。

| 组件 | 用途 | 源代码 | 许可 |
| --- | --- | --- | --- |
| @ffmpeg/core 0.12.10 | 单线程视频和音频处理 | [ffmpeg.wasm 构建工程](https://github.com/ffmpegwasm/ffmpeg.wasm/tree/71aa99d37c02a7b4c435275ca9ef50e612f6efa1) · [FFmpeg n5.1.4](https://github.com/FFmpeg/FFmpeg/tree/n5.1.4) | npm 包声明 GPL-2.0-or-later，附 [GPL v2](licenses/COPYING.GPLv2.txt) 和 [GPL v3](licenses/COPYING.GPLv3.txt) |
| libheif-js 1.23.7 | 读取 HEIC、HEIF | [JS 包装](https://github.com/catdad-experiments/libheif-js/tree/58e826020e6d52021d9351427a4c037cbc554212) · [构建脚本](https://github.com/catdad-experiments/libheif-emscripten/tree/v1.23.7) · [libheif](https://github.com/strukturag/libheif/tree/12a259a5882dd99d45ec5fc77e296a3b620d1e2e) | [LGPL v3](licenses/libheif-js.txt) 和 [libheif 许可](licenses/libheif-wasm.txt) |
| fflate 0.8.2 | 生成 ZIP | [fflate 源码](https://github.com/101arrowz/fflate/tree/d3243651cb142e3e04f3e4bc037b9e985878f444) | [MIT](licenses/fflate.txt) |

[下载离线组件源码包](https://github.com/linkjiang7/video-processing/releases/download/all-v1.1.3/YingXia-Offline-Sources.zip)。归档含上述 npm 原包、相关上游仓库快照、编解码依赖、许可和校验清单。FFmpeg 构建所用的上游分支可能继续变化，归档清单保留了可读取的快照提交号。映匣打包使用的是 npm 发布的预编译文件，未声称通过重新编译 C/C++ 源码得到逐字节相同的 WebAssembly。

如需替换或修改组件，按上游构建说明生成对应的 UMD 或 WebAssembly 文件。运行 npm ci 后替换 [bundle.py](bundle.py) 读取的文件，再按[网页构建步骤](README.md#构建)重新打包。若要在手机使用，可再按[安卓构建说明](../android/)用自己的密钥签名。Windows 便携版使用独立的本机组件，见 [Windows 第三方清单](../windows/THIRD_PARTY.md)。
