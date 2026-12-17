"""Prepare a specific runtime only on a disposable Apple Silicon GitHub-hosted Mac."""
import json
import os
import re
import shutil
import subprocess
import time


def inventory():
    return json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', '--json']))


def find_runtime(data, target):
    candidates = []
    for row in data.get('runtimes', []):
        identifier = row.get('identifier', '')
        if not row.get('isAvailable') or '.iOS-' not in identifier:
            continue
        if row.get('version', '').split('.')[:2] != target.split('.'):
            continue
        standard = bool(re.search(r'\.iOS-\d+(?:-\d+){1,2}$', identifier))
        candidates.append((standard, identifier))
    return max(candidates)[1] if candidates else None


def install(target):
    # An Apple silicon runner can use either variant. Only fall back when
    # Xcode actually reports a missing variant, not on a failed installation.
    for variant in ('arm64', 'universal'):
        print(f'Fetching iOS {target} ({variant}) from Apple through Xcode', flush=True)
        result = subprocess.run(['xcodebuild', '-downloadPlatform', 'iOS', '-buildVersion', target,
                                 '-architectureVariant', variant], stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, errors='replace')
        print(result.stdout[-2200:], flush=True)
        if not result.returncode:
            return
        if variant == 'arm64' and 'not available for download' in result.stdout.lower():
            continue
        raise SystemExit(f'Xcode could not install the iOS {target} runtime (exit {result.returncode}).')


def prepare():
    if os.environ.get('RUNNER_ENVIRONMENT') != 'github-hosted' or os.environ.get('GITHUB_ACTIONS') != 'true':
        raise SystemExit('此脚本仅在临时 GitHub 运行器上准备模拟器。')
    target = os.environ['YINGXIA_RUNTIME']
    if target not in ('27.2', '27.3', '27.4'):
        raise SystemExit('Unsupported test runtime')
    print(f'Checking iOS {target}. Free space {shutil.disk_usage("/").free / 2**30:.1f} GiB.', flush=True)
    subprocess.run(['xcrun', 'simctl', 'list', 'runtimes'], check=True)
    data = inventory()
    identifier = find_runtime(data, target)
    if not identifier:
        # The SDK can be installed without a runtime. Ask Xcode for this OS only.
        install(target)
        for _ in range(30):
            data = inventory()
            identifier = find_runtime(data, target)
            if identifier:
                break
            time.sleep(2)
    if not identifier:
        raise SystemExit(f'iOS {target} is unavailable. No other OS was substituted.')
    print('Available runtime:', identifier)
    if any(d.get('isAvailable') and d['name'].startswith('iPhone')
           for d in data.get('devices', {}).get(identifier, [])):
        return
    types = {d['name']: d['identifier'] for d in data.get('devicetypes', [])}
    for model in ('iPhone 18 Pro', 'iPhone 17', 'iPhone 16', 'iPhone Duo'):
        if model not in types:
            continue
        attempt = subprocess.run(['xcrun', 'simctl', 'create', model, types[model], identifier])
        if attempt.returncode == 0:
            return
    raise SystemExit(f'No compatible iPhone available on iOS {target}.')


if __name__ == '__main__':
    prepare()
