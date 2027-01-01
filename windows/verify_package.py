"""Check a locally built package against this checkout. No access to user media."""
import argparse
import json
import marshal
from pathlib import Path, PurePosixPath
import subprocess
import tempfile
import zipfile

from PyInstaller.archive.readers import CArchiveReader

from build import ROOT, FF_FILES, MODEL_SHA, require_hash


def verify_bundle(app):
    exe = CArchiveReader(str(app / "映匣.exe"))
    pyz = exe.open_embedded_archive("PYZ.pyz")
    for name in ("main", "media", "service", "livephoto", "repair", "studio", "natural", "repair_motion", "repair_texture"):
        code = marshal.loads(exe.extract(name)) if name == "main" else pyz.extract(name)
        source = (ROOT / "app" / (name + ".py")).read_bytes()
        compiled = compile(source, code.co_filename, "exec", dont_inherit=True, optimize=0)
        if code != compiled:
            raise ValueError(f"程序模块不匹配 {name}")
    for file in (ROOT / "app/web").iterdir():
        if file.is_file():
            data = (app / "_internal/web" / file.name).read_bytes()
            if file.read_bytes().replace(b"\r\n", b"\n") != data.replace(b"\r\n", b"\n"):
                raise ValueError(f"界面文件不匹配 {file.name}")
    for name, expected in FF_FILES.items():
        require_hash(app / "bin" / name, expected)
    require_hash(app / "models/LaMa.onnx", MODEL_SHA)
    if any((app / "导出").iterdir()):
        raise ValueError("发布时导出目录必须为空")
    with zipfile.ZipFile(app / "第三方许可.zip") as notices:
        required = {"Python/LICENSE.txt", "LaMa-LICENSE.txt", "onnxruntime/LICENSE", "onnxruntime/ThirdPartyNotices.txt"}
        if notices.testzip() or not required.issubset(notices.namelist()):
            raise ValueError("第三方许可不完整")
    html = (app / "使用说明.html").read_text(encoding="utf8")
    if html.count("<dt>") != 17 or "{{" in html:
        raise ValueError("说明页不完整")
    print("应用代码、界面、依赖、许可和说明页检查通过")


def convert_sample(app):
    source = app / "实况测试样片/竖屏/映匣-竖屏.MOV"
    audio = app / "导出/提取 音频.mp3"
    subprocess.run([app / "bin/ffmpeg.exe", "-nostdin", "-v", "error", "-protocol_whitelist",
                    "file,pipe", "-format_whitelist", "mov,mp4,m4a,3gp,3g2,mj2", "-i", source, "-map", "0:a:0",
                    "-c:a", "libmp3lame", audio], check=True, timeout=45)
    report = subprocess.check_output([app / "bin/ffprobe.exe", "-v", "error", "-show_entries",
                                      "format=duration:stream=codec_name", "-of", "json", audio],
                                     timeout=30)
    info = json.loads(report)
    if (info["streams"][0]["codec_name"] != "mp3"
            or abs(float(info["format"]["duration"]) - 2.5) >= 0.12):
        raise ValueError("竖屏样片音频检查失败")
    print("从测试样片提取 MP3 成功", info["format"]["duration"], "秒")


def verify(path):
    with zipfile.ZipFile(path) as z, tempfile.TemporaryDirectory(prefix="映匣 验收-") as temp:
        seen = set()
        for name in z.namelist():
            p = PurePosixPath(name)
            if (not name.startswith("映匣/") or ".." in p.parts or "\\" in name or ":" in name
                    or name.casefold() in seen or name.endswith(("偏好.json", ".dpapi", ".p12", ".log"))
                    or (name.startswith("映匣/导出/") and name != "映匣/导出/")):
                raise ValueError(f"意外的压缩包文件名 {name}")
            seen.add(name.casefold())
        z.extractall(temp)
        app = Path(temp) / "映匣"
        verify_bundle(app)
        # Only run the new binary after its source, model and bundled UI pass.
        subprocess.run([str(app / "映匣.exe"), "--check-studio"], cwd=app, check=True, timeout=180)
        print("成品实跑通过 · AI 推理、四图壁纸、中文水印")
        convert_sample(app)
        print("压缩包验收通过", len(seen), "项")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("zip", type=Path, help="本地构建的便携版 ZIP")
    verify(parser.parse_args().zip)
