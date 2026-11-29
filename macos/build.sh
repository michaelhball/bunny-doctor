#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
out="${1:-$root/dist}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
app="$scratch/Appointment Watch.app"
resources="$app/Contents/Resources"
mkdir -p "$resources/checker" "$app/Contents/MacOS"
arch="$(uname -m)"
case "$arch" in arm64) target=aarch64 ;; x86_64) target=x86_64 ;; *) exit 1 ;; esac
read -r release version checksum < <(python3 -c 'import json,sys; d=json.load(open("macos/runtime.json")); print(d["release"],d["python"],d["sha256"][sys.argv[1]])' "$target")
asset="cpython-${version}%2B${release}-${target}-apple-darwin-install_only_stripped.tar.gz"
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
  "https://github.com/astral-sh/python-build-standalone/releases/download/$release/$asset" -o "$scratch/runtime.tar.gz"
echo "$checksum  $scratch/runtime.tar.gz" | shasum -a 256 -c -
tar xzf "$scratch/runtime.tar.gz" -C "$resources"
# The app never installs packages. Exclude pip and its vendored dependency tree.
stdlib="$resources/python/lib/python${version%.*}"
rm -rf "$stdlib"/site-packages/pip "$stdlib"/site-packages/pip-*.dist-info "$stdlib/ensurepip"
rm -f "$resources/python/bin"/pip*
cp availability.py monitor.py macos/bridge.py "$resources/checker/"
cp macos/AppIcon.icns "$resources/"
cp LICENSE "$resources/MIT-LICENSE.txt"
cp macos/Info.plist "$app/Contents/Info.plist"
xcrun swiftc -parse-as-library -swift-version 5 -O -target "$arch-apple-macos13.0" -module-cache-path "$scratch/modules" macos/*.swift -o "$app/Contents/MacOS/AppointmentWatch"
if [[ "${GITHUB_REF_TYPE:-}" == tag ]]; then
  bundle_version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
  [[ "$GITHUB_REF_NAME" == "v$bundle_version" ]] || { echo "Tag must match v$bundle_version" >&2; exit 1; }
fi
"$resources/python/bin/python3" -B -m unittest -v
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/AppointmentWatch" --smoke-test
archive="$scratch/Appointment-Watch-$arch.zip"
ditto -c -k --keepParent "$app" "$archive"
mv -f "$archive" "$out/"
echo "$out/Appointment-Watch-$arch.zip"
