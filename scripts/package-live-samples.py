"""Build a deterministic synthetic sample ZIP and a standalone, offline preview guide."""
from pathlib import Path
import base64
import hashlib
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SAMPLES = ROOT / 'YingXiaTests'
GUIDE = """映匣 · 导入实况照片

每个样片文件夹里只有两份文件，一张 JPG 封面和一段 MOV 视频。
样片为测试图案，含提示音，建议先调低音量。

1. 在 iPhone 的「文件」中轻点压缩包解压。
2. 打开映匣 → 视频转实况 → 导入已有配对 → 从「文件」导入。
3. 打开一个样片文件夹，同时选择同名 JPG 和 MOV。
4. 点「验证与预览」，长按画面查看动态效果。
5. 点「保存到相册」，到「照片」确认只新增一张实况，长按可以播放。

建议先试 Android 横屏。横屏为 640 × 360、3 秒，竖屏为 360 × 640、2.5 秒。
安卓样片由 iQOO 13 的映匣导出，Windows 样片由电脑上的映匣导出。
传输自己的实况时请保留原始配对，避免分别发送图片和视频或清除封面 EXIF。
建议把两份文件作为同一个 ZIP 发送。更换文件名无法修复错误配对。
"""


def digest(data):
    return hashlib.sha256(data).hexdigest()


def guide(archive):
    def uri(kind, path):
        return 'data:' + kind + ';base64,' + base64.b64encode(path.read_bytes()).decode('ascii')

    template = (ROOT / 'scripts/live-guide.html').read_text(encoding='utf-8')
    values = {
        'MARK': uri('image/svg+xml', ROOT / 'windows/app/web/mark.svg'),
        'QR': uri('image/png', ROOT / 'docs/live-transfer-qr.png'),
        'ZIP': uri('application/zip', archive),
        'DIGEST': digest(archive.read_bytes()),
    }
    for key, name in [('AL', 'android-landscape'), ('AP', 'android-portrait'),
                      ('WL', 'desktop-landscape'), ('WP', 'desktop-portrait')]:
        values[key + '_JPG'] = uri('image/jpeg', SAMPLES / (name + '.jpg'))
        # The original MOVs are AVC + AAC. Use the browser-compatible MP4 media type.
        values[key + '_MOV'] = uri('video/mp4', SAMPLES / (name + '.mov'))
    for key, value in values.items():
        token = '{{' + key + '}}'
        assert template.count(token) == 1, key
        template = template.replace(token, value)
    assert '{{' not in template
    return template.encode('utf-8')


def files():
    entries = {'先读我.txt': GUIDE.encode('utf-8-sig')}
    for origin, platform in [('android', 'Android'), ('desktop', 'Windows')]:
        for position, direction in [('landscape', '横屏'), ('portrait', '竖屏')]:
            stem = f'{origin}-{position}'
            for ext in ('jpg', 'mov'):
                name = f'{stem}.{ext}'
                body = (SAMPLES / name).read_bytes()
                if ext == 'jpg':
                    assert body.startswith(b'\xff\xd8') and b'Apple iOS' in body
                else:
                    assert b'com.apple.quicktime.content.identifier' in body
                    assert b'com.apple.quicktime.still-image-time' in body
                entries[f'{platform}-{direction}/{name}'] = body
    entries['SHA256SUMS.txt'] = ''.join(
        f'{digest(body)}  {name}\n' for name, body in entries.items()
    ).encode('utf-8')
    return entries


def main():
    entries = files()
    out = ROOT / 'build' / 'YingXia-LivePhoto-Transfer.zip'
    if '--check' not in sys.argv:
        out.parent.mkdir(exist_ok=True)
        # Store the already-compressed media as-is so zlib versions do not affect the file.
        with zipfile.ZipFile(out, 'w', compression=zipfile.ZIP_STORED) as archive:
            for name, body in entries.items():
                item = zipfile.ZipInfo(name, date_time=(2026, 12, 18, 0, 0, 0))
                item.create_system = 3
                item.external_attr = 0o100644 << 16
                archive.writestr(item, body)
    with zipfile.ZipFile(out) as archive:
        assert archive.namelist() == list(entries)
        assert archive.testzip() is None
        for name, body in entries.items():
            assert archive.read(name) == body
    print('Verified four original pairs:', out.name, out.stat().st_size, digest(out.read_bytes()))
    html = out.with_name('YingXia-LivePhoto-Guide.html')
    page = guide(out)
    if '--check' not in sys.argv:
        html.write_bytes(page)
    assert html.read_bytes() == page
    print('Verified embedded guide:', html.name, html.stat().st_size, digest(page))


if __name__ == '__main__':
    main()
