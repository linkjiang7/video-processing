#!/usr/bin/env python3
"""Fetch only pinned static inference data, at build time. Never called from the app."""
import argparse
from hashlib import sha256
from pathlib import Path
from tempfile import NamedTemporaryFile
from urllib.parse import urlsplit
from urllib.request import Request, urlopen
import time

ROOT = Path(__file__).resolve().parents[1]
IOS = "https://huggingface.co/cuberone/LaMa-CoreML-INT8/resolve/6dd2d9f3b734ba964af59b5c4ee73c190a2bf7d7/LaMa-INT8.mlpackage/"
IOS_FILES = {
    "Manifest.json": (617, "c44596f81024d210157980dcfc89f5468b0b539bc4a30466dbce5fb4ffb32b3a"),
    "Data/com.apple.CoreML/model.mlmodel": (1234027, "c70ff2fa5f0f0eaf7564fdfc4428fef3b70e80e62ddd9101daa29f3765eb6d41"),
    "Data/com.apple.CoreML/weights/weight.bin": (56432832, "82f34886c5b16f9a1b88fc2f50553bea4c5237fccd8400b1c942e4be629a9138"),
}


def matches(path, size, digest):
    if not path.is_file() or path.stat().st_size != size:
        return False
    check = sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1048576), b""):
            check.update(chunk)
    return check.hexdigest() == digest


def transfer(address, target, size, digest, offline):
    if matches(target, size, digest):
        print("Verified", target.name)
        return
    if offline:
        raise SystemExit(f"Missing or invalid model data in {target}")
    target.parent.mkdir(exist_ok=True, parents=True)
    for attempt in range(3):
        pending = None
        try:
            request = Request(address, headers={"Accept-Encoding": "identity", "User-Agent": "YingXiaBuild/1.3"})
            with urlopen(request, timeout=100) as response:
                if response.status != 200 or urlsplit(response.url).scheme != "https":
                    raise OSError("Unexpected model response")
                with NamedTemporaryFile(dir=target.parent, delete=False) as tmp:
                    pending = Path(tmp.name)
                    for chunk in iter(lambda: response.read(512 * 1024), b""):
                        tmp.write(chunk)
                        if tmp.tell() > size:
                            raise OSError("Oversized model")
            if not matches(pending, size, digest):
                raise OSError("Incorrect model hash or length")
            pending.replace(target)
            print("Verified", target.name)
            return
        except OSError as error:
            if attempt == 2:
                raise SystemExit(f"Cannot verify {target.name} ({type(error).__name__}). Check the network or supply the pinned file.") from None
            time.sleep(2 ** attempt)
        finally:
            if pending is not None:
                pending.unlink(missing_ok=True)


WIN = "https://huggingface.co/opencv/inpainting_lama/resolve/aee6d22f0a13e5e35af1c9a1c3afd62841fc6f3f/inpainting_lama_2025jan.onnx"
WIN_SOURCE = (92591623, "7df918ac3921d3daf0aae1d219776cf0dc4e4935f035af81841b40adcf74fdf2")
WIN_MODEL = (90989683, "2586a9ec1f6851223b9e2c88ed2252d44ed4cbc7351f83929ae94cb4f54f39b8")


def prepare_windows(offline):
    dest = ROOT / "windows" / "models"
    output = dest / "LaMa.onnx"
    if matches(output, *WIN_MODEL):
        print("Verified", output.name)
        return
    if offline:
        raise SystemExit("Run python scripts/prepare-repair.py windows before building the app")
    source = dest / "opencv-lama.onnx"
    transfer(WIN, source, *WIN_SOURCE, False)
    import onnx  # build-time only, never part of the inference runtime
    model = onnx.load(source, load_external_data=False)
    if any(t.external_data for t in model.graph.initializer):
        raise SystemExit("Expected a standalone ONNX graph")
    onnx.checker.check_model(model)
    # Keep all weights and operators. The Fourier blocks derive their shape at
    # run time. Allow a square crop at a multiple of 8 for smaller/temporal jobs.
    for value in list(model.graph.input) + list(model.graph.output):
        shape = value.type.tensor_type.shape.dim
        shape[0].dim_value = 1
        for axis in shape[2:]:
            axis.dim_param = "side"
    del model.graph.value_info[:]
    onnx.checker.check_model(model)
    with NamedTemporaryFile(dir=dest, delete=False) as tmp:
        pending = Path(tmp.name)
    try:
        onnx.save(model, pending)
        if not matches(pending, *WIN_MODEL):
            raise SystemExit("Unexpected ONNX export. Install the pinned build dependencies.")
        pending.replace(output)
    finally:
        pending.unlink(missing_ok=True)
    print("Verified", output.name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=("ios", "windows"))
    parser.add_argument("--check", action="store_true", help="Fail on missing or corrupt data without downloading")
    args = parser.parse_args()
    if args.platform == "windows":
        prepare_windows(args.check)
    if args.platform == "ios":
        dest = ROOT / "YingXia" / "RepairNet.mlpackage"
        for name, (size, digest) in IOS_FILES.items():
            transfer(IOS + name, dest / name, size, digest, args.check)
        if any(p.is_symlink() or (p.is_file() and p.relative_to(dest).as_posix() not in IOS_FILES)
               for p in dest.rglob("*")):
            raise SystemExit("Unexpected Core ML package contents")


if __name__ == "__main__":
    main()
