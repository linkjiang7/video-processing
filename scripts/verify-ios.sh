#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "$PWD/build-ios.XXXXXX")"
artifacts="$PWD/build"
mkdir -p "$artifacts"
project=(-project YingXia.xcodeproj -scheme YingXia -derivedDataPath "$work/DerivedData")
python3 scripts/prepare-repair.py ios
xcodebuild -version
xcodebuild -list -project YingXia.xcodeproj
xcrun simctl list --json > "$work/devices.json"
device="$(python3 - "$work/devices.json" <<'PY'
import json, os, re, sys
inventory = json.load(open(sys.argv[1]))
versions = {item['identifier']: item.get('version', '') for item in inventory.get('runtimes', [])}
target = tuple(map(int, os.environ['YINGXIA_RUNTIME'].split('.'))) if os.getenv('YINGXIA_RUNTIME') else ()
phones = []
for runtime, items in inventory['devices'].items():
    if '.iOS-' not in runtime: continue
    # Xcode 27 has hardware-specific runtimes such as iOS-27-2-iPhone19-4.
    # Only the OS version is numeric. Prefer a standard phone runtime if both exist.
    suffix = runtime.split('.iOS-', 1)[1]
    match = re.match(r'^\d+(?:\.\d+){0,2}', versions.get(runtime) or suffix.replace('-', '.'))
    if not match: continue
    version = tuple(map(int, match.group().split('.')))
    if version[:len(target)] != target: continue
    standard = bool(re.fullmatch(r'\d+(?:-\d+){0,2}', suffix))
    for device in items:
        if version >= (17,) and device['name'].startswith('iPhone') and device.get('isAvailable'):
            # Prefer a standard-width iPhone over a model that may be absent on older runtimes.
            preferred = device['name'] in ('iPhone 16', 'iPhone 17', 'iPhone 18 Pro')
            phones.append((version, standard, preferred, device['name'], device['udid']))
if not phones:
    sys.exit('未找到指定的 iPhone 模拟器，请检查 Xcode 中已安装的 iOS 版本。')
version, _, _, model, identifier = max(phones)
print(f"Selected {model} running iOS {'.'.join(map(str,version))}", file=sys.stderr)
print(identifier)
PY
)"
echo "Testing on $device"
sim=(-configuration Debug -destination "platform=iOS Simulator,id=$device")
if [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]; then
  # Only the temporary simulator test build is allowed to inspect its synthetic photo library.
  # Only this CI build includes the fixture files in the application bundle.
  sim+=('EXCLUDED_SOURCE_FILE_NAMES='
        'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) YINGXIA_CI_PHOTOS'
        'INFOPLIST_KEY_NSPhotoLibraryUsageDescription=Verify synthetic Live Photos in CI only.')
fi
echo "::group::生成未签名 arm64 应用"
xcodebuild "${project[@]}" -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build | tee "$artifacts/Release.log"
echo "::endgroup::"
app="$work/DerivedData/Build/Products/Release-iphoneos/YingXia.app"
test -s "$app/YingXia"
test -s "$app/Assets.car"
test -s "$app/PrivacyInfo.xcprivacy"
test -d "$app/RepairNet.mlmodelc"
test -s "$app/LaMa-LICENSE.txt"
for fixture in YingXiaTests/{android,desktop}-{landscape,portrait}.{jpg,mov}; do
  if [[ -e "$app/$(basename "$fixture")" ]]; then
    echo "Test fixture found in Release: $fixture" >&2
    exit 1
  fi
done
plutil -lint "$app/Info.plist" "$app/PrivacyInfo.xcprivacy"
/usr/libexec/PlistBuddy -c "Print :NSPhotoLibraryAddUsageDescription" "$app/Info.plist"
if /usr/libexec/PlistBuddy -c "Print :NSPhotoLibraryUsageDescription" "$app/Info.plist" >/dev/null 2>&1; then
  echo 'Unexpected read permission in Release' >&2
  exit 1
fi
lipo "$app/YingXia" -verify_arch arm64
mkdir "$work/Payload"
ditto "$app" "$work/Payload/YingXia.app"
(cd "$work" && /usr/bin/zip -qry "$work/YingXia-unsigned.ipa" Payload)
mv "$work/YingXia-unsigned.ipa" "$artifacts/"
unzip -tq "$artifacts/YingXia-unsigned.ipa"
(cd "$artifacts" && shasum -a 256 YingXia-unsigned.ipa > SHA256.txt)

echo "::group::编译模拟器应用与测试"
xcodebuild "${project[@]}" "${sim[@]}" build-for-testing | tee "$artifacts/Build.log"
echo "::endgroup::"
if [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]; then
  simapp="$work/DerivedData/Build/Products/Debug-iphonesimulator/YingXia.app"
  for fixture in YingXiaTests/{android,desktop}-{landscape,portrait}.{jpg,mov}; do
    cmp "$fixture" "$simapp/$(basename "$fixture")"
  done
  echo "All 4 imported Live Photo pairs match their synthetic originals"
fi
echo "Booting iOS Simulator"
xcrun simctl bootstatus "$device" -b | tee "$artifacts/Boot.log"
echo "Running app tests"
test_result=0
xcodebuild "${project[@]}" "${sim[@]}" -parallel-testing-enabled NO \
  -resultBundlePath "$work/Tests.xcresult" -test-timeouts-enabled YES \
  -default-test-execution-time-allowance 600 -maximum-test-execution-time-allowance 720 \
  test-without-building | tee "$artifacts/Tests.log" || test_result=$?
test -d "$work/Tests.xcresult"
xcrun xcresulttool get test-results summary --path "$work/Tests.xcresult" > "$artifacts/Tests.json"
xcrun xcresulttool export attachments --path "$work/Tests.xcresult" --output-path "$work/Attachments"
python3 - "$artifacts" "$work/Attachments" <<'PY'
import json, os, re, shutil, sys
from pathlib import Path
dest, source = map(Path, sys.argv[1:])
s = json.loads((dest/'Tests.json').read_text())
print('Test summary', s.get('result'), 'passed', s.get('passedTests'), 'skipped', s.get('skippedTests'))
manifest = json.loads((source/'manifest.json').read_text())
def attachments(node):
    if isinstance(node, list):
        for item in node: yield from attachments(item)
    if isinstance(node, dict):
        if 'exportedFileName' in node: yield node
        for item in node.values(): yield from attachments(item)
images = set()
repair_images = ('StudioWallProof', 'StudioWallFile', 'StudioMarkProof', 'StudioMarkFile',
                 'RepairAIPreview', 'RepairAIExport', 'RepairWhiteExport', 'RepairWhite', 'RepairStampExport', 'RepairStamp',
                 'RepairBox', 'RepairPreview', 'RepairExport')
for entry in attachments(manifest):
    name = entry.get('suggestedHumanReadableName', '')
    for tag in (*repair_images, 'RepairFailure', 'YingXiaHome', 'YingXiaLivePhoto', 'PhotoFailure', 'NavigationFailure'):
        if tag not in name: continue
        path = source/entry['exportedFileName']
        assert path.parent == source and path.read_bytes().startswith(b'\x89PNG\r\n\x1a\n')
        shutil.copyfile(path, dest/(tag.replace('YingXia','')+'.png'))
        print('Screenshot', name, path.stat().st_size)
        images.add(tag)
        break
log = (dest/'Tests.log').read_text()
expected = {name for path in Path.cwd().glob('YingXia*Tests/*.swift')
            for name in re.findall(r'(?m)^    func (test\w+)\(', path.read_text())}
if not (os.getenv('GITHUB_ACTIONS') == 'true' and os.getenv('RUNNER_ENVIRONMENT') == 'github-hosted'):
    expected.remove('testSavesEachPairAsOnePlayableLivePhotoInDisposableSimulator')
    expected.remove('testWallpaperAndWatermarkEditorsExport')
    expected.remove('testAIPreviewAndExportPhoto')
    expected.remove('testRepairEditorDrawUndoPreviewAndExport')
    expected.remove('testRepairExtractsFixedWhiteLettersInEditor')
    expected.remove('testRepairExtractsPhotoWhiteLettersInEditor')
missing = sorted(test for test in expected if test not in log)
assert expected and not missing, ('Missing tests', missing)
assert s['passedTests'] + s['skippedTests'] == len(expected), (s['passedTests'], s['skippedTests'], len(expected))
assert not s.get('expectedFailures')
if s['skippedTests']:
    assert s['skippedTests'] == 1 and re.search('testHEICOnCapableDevices.*skipped', log, re.I)
if os.getenv('YINGXIA_RUNTIME'):
    target = os.environ['YINGXIA_RUNTIME'].split('.')
    actual = s['devicesAndConfigurations'][0]['device']['osVersion']
    assert actual.split('.')[:len(target)] == target, (actual, target)
    print("Verified simulator OS", actual)
assert s['result'] == 'Passed' and s['failedTests'] == 0, s.get('testFailures')
assert {'YingXiaHome','YingXiaLivePhoto'} <= images, str(manifest)[:2000]
if os.getenv('GITHUB_ACTIONS') == 'true' and os.getenv('RUNNER_ENVIRONMENT') == 'github-hosted':
    assert set(repair_images) <= images, ('Missing editor screenshots', set(repair_images) - images)
PY
test "$test_result" -eq 0
echo "Unsigned device build and test reports are in $artifacts"
