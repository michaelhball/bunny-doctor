#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
out="${1:-$root/dist}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
app="$scratch/bunny doctor.app"
resources="$app/Contents/Resources"
mkdir -p "$resources/checker" "$app/Contents/MacOS"
arch="$(uname -m)"
case "$arch" in arm64) target=aarch64 ;; x86_64) target=x86_64 ;; *) exit 1 ;; esac
tools/bundle-runtime.sh "$target-apple-darwin" "$resources"
tools/fetch-sparkle.sh "$scratch/sparkle"
mkdir -p "$app/Contents/Frameworks"
ditto "$scratch/sparkle/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp "$scratch/sparkle/LICENSE" "$resources/Sparkle-LICENSE.txt"
cp availability.py monitor.py macos/bridge.py "$resources/checker/"
cp macos/AppIcon.icns macos/MenuBarIcon.pdf "$resources/"
cp LICENSE "$resources/MIT-LICENSE.txt"
cp macos/Info.plist "$app/Contents/Info.plist"
plutil -insert SUFeedURL -string "https://github.com/michaelhball/bunny-doctor/releases/latest/download/appcast-$arch.xml" "$app/Contents/Info.plist"
compiler=(xcrun swiftc -parse-as-library -swift-version 5 -O -target "$arch-apple-macos13.0" -module-cache-path "$scratch/modules")
"${compiler[@]}" macos/Model.swift macos/tests/AlertPermissionTests.swift -o "$scratch/permission-tests"
"$scratch/permission-tests"
"${compiler[@]}" -F "$app/Contents/Frameworks" -Xlinker -rpath -Xlinker @executable_path/../Frameworks macos/*.swift -o "$app/Contents/MacOS/AppointmentWatch"
if [[ "${GITHUB_REF_TYPE:-}" == tag ]]; then
  bundle_version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
  [[ "$GITHUB_REF_NAME" == "v$bundle_version" ]] || { echo "Tag must match v$bundle_version" >&2; exit 1; }
fi
"$resources/python/bin/python3" -B -m unittest -v
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/AppointmentWatch" --smoke-test
archive="$scratch/bunny-doctor-$arch.zip"
ditto -c -k --keepParent "$app" "$archive"
mv -f "$archive" "$out/"
echo "$out/bunny-doctor-$arch.zip"
