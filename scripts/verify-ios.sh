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
import json, sys
devices = json.load(open(sys.argv[1]))['devices']
phones = []
for runtime, items in devices.items():
    if '.iOS-' not in runtime: continue
    version = tuple(map(int, runtime.split('.iOS-')[1].split('-')))
    for device in items:
        if version >= (17,) and device['name'].startswith('iPhone') and device.get('isAvailable'):
            phones.append((version, device['name'], device['udid']))
if not phones:
    sys.exit('需要至少一个装有 iOS 17 或更新系统的 iPhone 模拟器。')
print(max(phones)[2])
PY
)"
echo "Testing on $device"
xcrun simctl bootstatus "$device" -b
sim=(-configuration Debug -destination "platform=iOS Simulator,id=$device")
xcodebuild "${project[@]}" "${sim[@]}" -parallel-testing-enabled NO \
  -resultBundlePath "$work/Tests.xcresult" test \
  | tee "$artifacts/Tests.log"
test -d "$work/Tests.xcresult"
xcrun xcresulttool get test-results summary --path "$work/Tests.xcresult" > "$artifacts/Tests.json"
python3 - "$artifacts/Tests.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
print('Test summary', s.get('result'), 'passed', s.get('passedTests'), 'skipped', s.get('skippedTests'))
assert s['result'] == 'Passed' and s['passedTests'] > 0 and s['failedTests'] == 0
PY
simapp="$work/DerivedData/Build/Products/Debug-iphonesimulator/YingXia.app"
xcrun simctl install "$device" "$simapp"
bundleID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$simapp/Info.plist")"
xcrun simctl launch --terminate-running-process "$device" "$bundleID" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
sleep 4
xcrun simctl io "$device" screenshot "$artifacts/Home.png"
xcrun simctl terminate "$device" "$bundleID"
xcodebuild "${project[@]}" -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build | tee "$artifacts/Release.log"
app="$work/DerivedData/Build/Products/Release-iphoneos/YingXia.app"
test -s "$app/YingXia"
test -s "$app/Assets.car"
test -s "$app/PrivacyInfo.xcprivacy"
plutil -lint "$app/Info.plist" "$app/PrivacyInfo.xcprivacy"
/usr/libexec/PlistBuddy -c "Print :NSPhotoLibraryAddUsageDescription" "$app/Info.plist"
lipo -verify_arch arm64 "$app/YingXia"
mkdir "$work/Payload"
ditto "$app" "$work/Payload/YingXia.app"
ditto -c -k --keepParent "$work/Payload" "$artifacts/YingXia-unsigned.ipa"
unzip -tq "$artifacts/YingXia-unsigned.ipa"
(cd "$artifacts" && shasum -a 256 YingXia-unsigned.ipa > SHA256.txt)
echo "Unsigned device build and test reports are in $artifacts"
