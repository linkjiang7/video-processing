"""Prepare the unsigned trial IPA for an existing YingXia test installation.

Only the bundle identifier changes. The original Actions artifact is read-only.
This script never signs an app, communicates with Apple, or touches a device.
"""
import argparse
import copy
import hashlib
import io
from pathlib import Path
import plistlib
from zipfile import ZipFile

BASE = 'Payload/YingXia.app/'
INFO = BASE + 'Info.plist'
APP_ID = 'com.linkjiang7.yingxia'
TRIAL_ID = APP_ID + '.trial'


def check(condition, message):
    if not condition:
        raise ValueError(message)


def package(source):
    output = io.BytesIO()
    with ZipFile(source) as old, ZipFile(output, 'w') as new:
        names = old.namelist()
        check(not old.testzip() and len(names) == len(set(names)), 'IPA 缺损或存在重复条目')
        check(all((p == 'Payload/' or p.startswith(BASE)) and '..' not in p and
                  '\\' not in p and ':' not in p for p in names), 'IPA 包含意外路径')
        check(not any('_CodeSignature/' in p or p.lower().endswith(
              ('.mobileprovision', '.p12', '.key', '.pem', '.cer', '.p8', '.xctest', '.log'))
              for p in names), '仅接受无签名和无描述文件的构建原件')
        info = plistlib.loads(old.read(INFO))
        check(info['CFBundleIdentifier'] == APP_ID and info['CFBundleExecutable'] == 'YingXia'
              and info['CFBundleDisplayName'] == '映匣', '不是映匣原始构建')
        check([k for k in info if k.endswith('UsageDescription')] == ['NSPhotoLibraryAddUsageDescription'],
              '请核对相册及其他权限声明')
        check(BASE + 'PrivacyInfo.xcprivacy' in names and BASE + 'Assets.car' in names,
              '资源或隐私文件缺失')
        check(old.getinfo(BASE + 'YingXia').external_attr >> 16 & 0o111, '主程序缺少执行权限')
        info['CFBundleIdentifier'] = TRIAL_ID
        for entry in old.infolist():
            data = old.read(entry)
            if entry.filename == INFO:
                data = plistlib.dumps(info, fmt=plistlib.FMT_BINARY, sort_keys=False)
            new.writestr(copy.copy(entry), data)
    data = output.getvalue()
    with ZipFile(source) as old, ZipFile(io.BytesIO(data)) as new:
        check(not new.testzip() and old.namelist() == new.namelist(), '文件清单不一致')
        for name in old.namelist():
            check(old.getinfo(name).external_attr == new.getinfo(name).external_attr, '文件权限发生变化')
            if name == INFO:
                x = plistlib.loads(old.read(name))
                y = plistlib.loads(new.read(name))
                check(x.pop('CFBundleIdentifier') == APP_ID and y.pop('CFBundleIdentifier') == TRIAL_ID
                      and x == y, '试装包的配置差异超出预期')
            else:
                check(old.read(name) == new.read(name), '包内文件发生意外变化')
    return data


def main():
    parser = argparse.ArgumentParser(description='生成映匣未签名试装包，保留原件')
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    data = package(args.source)
    with args.output.open('xb') as f:
        f.write(data)
    print(hashlib.sha256(data).hexdigest(), args.output.name)


if __name__ == '__main__':
    main()
