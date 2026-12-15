#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "$PWD/build-ios.XXXXXX")"
artifacts="$PWD/build"
mkdir -p "$artifacts"
project=(-project YingXia.xcodeproj -scheme YingXia -derivedDataPath "$work/DerivedData")
xcodebuild -version
xcodebuild -list -project YingXia.xcodeproj
xcrun simctl list devices available --json > "$work/devices.json"
device="$(python3 - "$work/devices.json" <<'PY'
import json, os, sys
devices = json.load(open(sys.argv[1]))['devices']
phones = []
for runtime, items in devices.items():
    if '.iOS-' not in runtime: continue
    version = tuple(map(int, runtime.split('.iOS-')[1].split('-')))
    if os.getenv('YINGXIA_RUNTIME') and version[0] != int(os.environ['YINGXIA_RUNTIME']): continue
    for device in items:
        if version >= (17,) and device['name'].startswith('iPhone') and device.get('isAvailable'):
            # Prefer a standard-width iPhone over a model that may be absent on older runtimes.
            preferred = device['name'] in ('iPhone 16', 'iPhone 17', 'iPhone 18 Pro')
            phones.append((version, preferred, device['name'], device['udid']))
if not phones:
    sys.exit('需要至少一个装有 iOS 17 或更新系统的 iPhone 模拟器。')
version, _, model, identifier = max(phones)
print(f"Selected {model} running iOS {'.'.join(map(str,version))}", file=sys.stderr)
print(identifier)
PY
)"
echo "Testing on $device"
sim=(-configuration Debug -destination "platform=iOS Simulator,id=$device")
simapp="$work/DerivedData/Build/Products/Debug-iphonesimulator/YingXia.app"
if [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]; then
  # Only the temporary simulator test build is allowed to inspect its synthetic photo library.
  sim+=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) YINGXIA_CI_PHOTOS'
        'INFOPLIST_KEY_NSPhotoLibraryUsageDescription=Verify synthetic Live Photos in CI only.')
fi
echo "::group::编译模拟器应用与测试"
xcodebuild "${project[@]}" "${sim[@]}" build-for-testing | tee "$artifacts/Build.log"
echo "::endgroup::"
echo "Booting iOS Simulator"
xcrun simctl bootstatus "$device" -b | tee "$artifacts/Boot.log"
xcrun simctl install "$device" "$simapp"
bundleID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$simapp/Info.plist")"
if [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]; then
  xcrun simctl privacy "$device" grant photos "$bundleID"
  xcrun simctl privacy "$device" grant photos-add "$bundleID"
fi
xcrun simctl launch --terminate-running-process "$device" "$bundleID" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
sleep 4
xcrun simctl io "$device" screenshot "$artifacts/Home.png"
xcrun simctl terminate "$device" "$bundleID"
echo "Running app tests"
xcodebuild "${project[@]}" "${sim[@]}" -parallel-testing-enabled NO \
  -resultBundlePath "$work/Tests.xcresult" -test-timeouts-enabled YES \
  -default-test-execution-time-allowance 180 -maximum-test-execution-time-allowance 360 \
  test-without-building | tee "$artifacts/Tests.log"
test -d "$work/Tests.xcresult"
xcrun xcresulttool get test-results summary --path "$work/Tests.xcresult" > "$artifacts/Tests.json"
python3 - "$artifacts/Tests.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
print('Test summary', s.get('result'), 'passed', s.get('passedTests'), 'skipped', s.get('skippedTests'))
assert s['result'] == 'Passed' and s['passedTests'] >= 25 and s['failedTests'] == 0
PY
echo "::group::生成未签名 arm64 应用"
xcodebuild "${project[@]}" -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build | tee "$artifacts/Release.log"
echo "::endgroup::"
app="$work/DerivedData/Build/Products/Release-iphoneos/YingXia.app"
test -s "$app/YingXia"
test -s "$app/Assets.car"
test -s "$app/PrivacyInfo.xcprivacy"
plutil -lint "$app/Info.plist" "$app/PrivacyInfo.xcprivacy"
/usr/libexec/PlistBuddy -c "Print :NSPhotoLibraryAddUsageDescription" "$app/Info.plist"
if /usr/libexec/PlistBuddy -c "Print :NSPhotoLibraryUsageDescription" "$app/Info.plist" >/dev/null 2>&1; then
  echo 'Unexpected read permission in Release' >&2
  exit 1
fi
lipo -verify_arch arm64 "$app/YingXia"
mkdir "$work/Payload"
ditto "$app" "$work/Payload/YingXia.app"
ditto -c -k --keepParent "$work/Payload" "$artifacts/YingXia-unsigned.ipa"
unzip -tq "$artifacts/YingXia-unsigned.ipa"
(cd "$artifacts" && shasum -a 256 YingXia-unsigned.ipa > SHA256.txt)
echo "Unsigned device build and test reports are in $artifacts"
