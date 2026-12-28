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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=("ios",))
    parser.add_argument("--check", action="store_true", help="Fail on missing or corrupt data without downloading")
    args = parser.parse_args()
    if args.platform == "ios":
        dest = ROOT / "YingXia" / "RepairNet.mlpackage"
        for name, (size, digest) in IOS_FILES.items():
            transfer(IOS + name, dest / name, size, digest, args.check)
        if any(p.is_symlink() or (p.is_file() and p.relative_to(dest).as_posix() not in IOS_FILES)
               for p in dest.rglob("*")):
            raise SystemExit("Unexpected Core ML package contents")


if __name__ == "__main__":
    main()
