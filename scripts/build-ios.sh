#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p ios/Vendor dist
fetch() {
  local url="$1" asset="$2" sha="$3" repository="$4" tag="$5"
  if ! curl -fLsS --retry 2 "$url/$asset" -o "$scratch/$asset"; then
    gh release download "$tag" -R "$repository" -p "$asset" -O "$scratch/$asset" --clobber
  fi
  (cd "$scratch" && echo "$sha  $asset" | shasum -a 256 -c -)
}
fetch https://github.com/jkcoxson/idevice/releases/download/v0.1.68 idevice-xcframework-v0.1.68.zip \
  c9eccdd1942de756d746a2569d93302774ab0eff1cff314ec8118f768b3d8dc7 jkcoxson/idevice v0.1.68
fetch https://github.com/yonaskolb/XcodeGen/releases/download/2.46.0 xcodegen.zip \
  4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806 yonaskolb/XcodeGen 2.46.0
unzip -q "$scratch/idevice-xcframework-v0.1.68.zip" -d "$scratch/native"
unzip -q "$scratch/xcodegen.zip" -d "$scratch/generator"
ditto "$scratch/native/swift/IDevice.xcframework" ios/Vendor/IDevice.xcframework
"$scratch/generator/xcodegen/bin/xcodegen" generate --spec ios/project.yml --project ios
swift test --package-path core
simulator="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
runtimes = json.load(sys.stdin)["devices"]
for name in sorted(runtimes, reverse=True):
    for device in runtimes[name]:
        if device["name"].startswith("iPhone") and device.get("isAvailable", False):
            print(device["udid"])
            sys.exit(0)
')"
if [[ -n "$simulator" ]]; then
  xcodebuild -project ios/RoutePilot.xcodeproj -scheme RoutePilot -configuration Debug \
    -destination "id=$simulator" -derivedDataPath "$scratch/simulator" \
    -parallel-testing-enabled NO test
else
  echo "::warning::No available iPhone simulator runtime. Running an iOS Simulator compile only."
  xcodebuild -project ios/RoutePilot.xcodeproj -scheme RoutePilot -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$scratch/simulator" \
    CODE_SIGNING_ALLOWED=NO build
fi
xcodebuild -project ios/RoutePilot.xcodeproj -scheme RoutePilot -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$scratch/device" \
  ARCHS=arm64 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
mkdir "$scratch/Payload"
ditto "$scratch/device/Build/Products/Release-iphoneos/RoutePilot.app" "$scratch/Payload/RoutePilot.app"
ditto -c -k --norsrc --keepParent "$scratch/Payload" "$scratch/RoutePilot.ipa"
python3 scripts/verify_ipa.py "$scratch/RoutePilot.ipa"
mv "$scratch/RoutePilot.ipa" "$root/dist/RoutePilot.ipa"
(cd dist && shasum -a 256 RoutePilot.ipa > RoutePilot.ipa.sha256)
