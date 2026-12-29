"""Build the Windows x64 folder and ZIP from a checkout, without system installs."""
import argparse
import base64
import hashlib
import io
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from importlib import metadata

ROOT = Path(__file__).resolve().parent
BIN = ROOT / "bin"
ARCHIVE = "YingXia-Windows-x64.zip"
MODEL = ROOT / "models/LaMa.onnx"
MODEL_SHA = "2586a9ec1f6851223b9e2c88ed2252d44ed4cbc7351f83929ae94cb4f54f39b8"
FF_URL = ("https://github.com/GyanD/codexffmpeg/releases/download/9.1/"
          "ffmpeg-9.1-essentials_build.zip")
FF_ZIP = "b9bbbb3acece000cbeec994f856649354e52c773807841e78908374b24d658fd"
FF_FILES = {
    "ffmpeg.exe": "ed8f66cb877087a96f5bbb40a2944f0e764f2ad8870d5cb647360d912e62bc07",
    "ffprobe.exe": "df0199f606faa88e9ad192732a7c3987acfb647663534c297772e17730611a08",
    "README.txt": "693a04eb542211fceb84169b073578311c0fed751d716ff90806e0818c71e780",
    "LICENSE": "8ceb4b9ee5adedde47b31e975c1d90c73ad27b6b165a1dcd80c7c545eb65b903",
}


def sha(path):
    with open(path, "rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def require_hash(path, expected):
    if sha(path) != expected:
        raise ValueError(f"文件校验失败，请核对版本和来源：{path.name}")


def prepare(archive=None, download=False):
    if not all((BIN / name).is_file() for name in FF_FILES):
        if not (archive or download):
            raise FileNotFoundError("请提供 --ffmpeg-zip 或使用 --download-ffmpeg 准备 bin 目录")
        with tempfile.TemporaryDirectory(dir=ROOT) as directory:
            stage = Path(directory)
            if download:
                archive = stage / "tools.zip"
                with urllib.request.urlopen(FF_URL, timeout=90) as src, archive.open("xb") as out:
                    shutil.copyfileobj(src, out)
            require_hash(archive, FF_ZIP)
            with zipfile.ZipFile(archive) as z:
                for name, expected in FF_FILES.items():
                    member = "ffmpeg-9.1-essentials_build/" + ("bin/" if name.endswith(".exe") else "") + name
                    with z.open(member) as src, (stage / name).open("xb") as out:
                        shutil.copyfileobj(src, out)
                    require_hash(stage / name, expected)
            BIN.mkdir(exist_ok=True)
            for name, expected in FF_FILES.items():
                if (BIN / name).exists():
                    require_hash(BIN / name, expected)
                else:
                    (stage / name).rename(BIN / name)
    for name, expected in FF_FILES.items():
        require_hash(BIN / name, expected)
    print("FFmpeg 和 ffprobe 校验通过", flush=True)


def archive_file(z, name, data):
    entry = zipfile.ZipInfo(name, date_time=(2026, 12, 18, 0, 0, 0))
    z.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=4)


def notices(target):
    with zipfile.ZipFile(target / "第三方许可.zip", "x") as z:
        archive_file(z, "THIRD_PARTY.md", (ROOT / "THIRD_PARTY.md").read_bytes())
        archive_file(z, "requirements.txt", (ROOT / "requirements.txt").read_bytes())
        for p in sorted((ROOT / "licenses").glob("*.txt")):
            archive_file(z, p.name, p.read_bytes())
        for name in ["LICENSE", "README.txt"]:
            archive_file(z, "FFmpeg/" + name, (BIN / name).read_bytes())
        archive_file(z, "Python/LICENSE.txt", (Path(sys.base_prefix) / "LICENSE.txt").read_bytes())
        for line in (ROOT / "requirements.txt").read_text(encoding="utf8").splitlines():
            name, version = line.split("==")
            dist = metadata.distribution(name)
            if dist.version != version:
                raise ValueError(f"依赖版本与 requirements.txt 不一致：{name}")
            for file in sorted(dist.files or []):
                if file.as_posix() in ("onnxruntime/LICENSE", "onnxruntime/ThirdPartyNotices.txt"):
                    archive_file(z, file.as_posix(), dist.locate_file(file).read_bytes())
                    continue
                if (".dist-info/" not in file.as_posix() or ".." in file.parts or file.is_absolute()
                        or not any(part.lower().startswith(("license", "copying", "notice"))
                                   for part in file.parts[1:])):
                    continue
                archive_file(z, file.as_posix(), dist.locate_file(file).read_bytes())


def guide(target):
    fixtures = ROOT / "samples"
    if not fixtures.exists():
        fixtures = ROOT.parent / "YingXiaTests"
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as samples:
        for kind, label in [("landscape", "横屏"), ("portrait", "竖屏")]:
            for ext in ("jpg", "mov"):
                src = fixtures / f"desktop-{kind}.{ext}"
                name = f"实况测试样片/{label}/映匣-{label}.{ext.upper()}"
                (target / name).parent.mkdir(exist_ok=True, parents=True)
                shutil.copyfile(src, target / name)
                archive_file(samples, name, src.read_bytes())

    def uri(content, mime):
        return f"data:{mime};base64," + base64.b64encode(content).decode("ascii")

    parts = {
        "mark": uri((ROOT / "app/web/mark.svg").read_bytes(), "image/svg+xml"),
        "scene": uri((ROOT / "app/web/scene.svg").read_bytes(), "image/svg+xml"),
        "screen": uri((ROOT / "docs/home.png").read_bytes(), "image/png"),
        "examples": uri(data.getvalue(), "application/zip"),
        "clip": uri((fixtures / "desktop-landscape.mov").read_bytes(), "video/mp4"),
        "poster": uri((fixtures / "desktop-landscape.jpg").read_bytes(), "image/jpeg"),
    }
    html = (ROOT / "docs/guide.html").read_text(encoding="utf8")
    for name, value in parts.items():
        html = html.replace("{{" + name + "}}", value)
    if "{{" in html:
        raise ValueError("说明页包含未填充内容")
    (target / "使用说明.html").write_bytes(html.encode("utf8"))


def package(app, dest):
    (app / "bin").mkdir()
    for file in FF_FILES:
        shutil.copyfile(BIN / file, app / "bin" / file)
    (app / "models").mkdir()
    shutil.copyfile(MODEL, app / "models/LaMa.onnx")
    require_hash(app / "models/LaMa.onnx", MODEL_SHA)
    (app / "导出").mkdir()
    shutil.copyfile(ROOT / "THIRD_PARTY.md", app / "第三方组件.md")
    notices(app)
    guide(app)
    result = dest / ARCHIVE
    with zipfile.ZipFile(result, "x") as z:
        for file in sorted(app.rglob("*")):
            if file.is_symlink() or file.is_junction():
                raise ValueError("程序目录中不应有链接")
            if file.is_file():
                archive_file(z, file.relative_to(dest).as_posix(), file.read_bytes())
        archive_file(z, "映匣/导出/", b"")
    with zipfile.ZipFile(result) as z:
        error = z.testzip()
        if error:
            raise ValueError(f"压缩包校验失败 {error}")
    print(sha(result), result, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--ffmpeg-zip", type=Path, help="使用本地 Gyan 9.1 essentials ZIP")
    source.add_argument("--download-ffmpeg", action="store_true", help="从 GitHub 下载固定版本")
    parser.add_argument("--prepare-only", action="store_true", help="仅准备并检查 bin 目录")
    parser.add_argument("--output", type=Path, help="在指定目录下创建全新构建子目录")
    args = parser.parse_args()
    if sys.platform != "win32" or sys.maxsize <= 2 ** 32 or sys.version_info[:2] != (3, 13):
        parser.error("请在 Windows 中使用 x64 Python 3.13")
    prepare(args.ffmpeg_zip, args.download_ffmpeg)
    if args.prepare_only:
        return
    if not MODEL.exists():
        raise SystemExit("请先运行 python ../scripts/prepare-repair.py windows")
    require_hash(MODEL, MODEL_SHA)
    folder = args.output.resolve() if args.output else ROOT
    folder.mkdir(exist_ok=True, parents=True)
    dest = Path(tempfile.mkdtemp(prefix="dist-", dir=folder))
    print("构建目录", dest, flush=True)
    subprocess.run([sys.executable, "-X", "utf8", "-m", "PyInstaller", "--clean",
                    "--distpath", dest, "--workpath", dest / "build", ROOT / "映匣.spec"], cwd=ROOT, check=True)
    package(dest / "映匣", dest)


if __name__ == "__main__":
    main()
