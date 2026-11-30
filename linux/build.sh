#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Linux ]] || { echo "Build on a GNU/Linux host." >&2; exit 1; }
arch=$(uname -m)
case "$arch" in aarch64|x86_64) ;; *) echo "Unsupported Linux architecture: $arch" >&2; exit 1 ;; esac
version=$(python3 -c 'import plistlib; print(plistlib.load(open("macos/Info.plist", "rb"))["CFBundleShortVersionString"])')
if [[ ${GITHUB_REF_TYPE:-} == tag && ${GITHUB_REF_NAME:-} != "v$version" ]]; then
    echo "Expected tag v$version" >&2
    exit 1
fi
out=${1:-dist}
mkdir -p "$out"
out=$(cd "$out" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
bundle="$scratch/bunny-doctor"
source_dir="$scratch/checker"
mkdir -p "$bundle" "$source_dir"
tools/bundle-runtime.sh "$arch-unknown-linux-gnu" "$bundle"
cp monitor.py "$source_dir/__main__.py"
cp availability.py "$source_dir/"
python3 -m zipapp "$source_dir" -o "$bundle/checker.pyz"
cp linux/bunny-doctor LICENSE README.md "$bundle/"
mkdir -p "$bundle/.github"
cp .github/bunny-stethoscope.svg .github/bunny-wordmark.svg "$bundle/.github/"
ln -s bunny-doctor "$bundle/appointment-watch"
echo "$version" > "$bundle/VERSION"
"$bundle/python/bin/python3" -B -m unittest -q
name="bunny-doctor-v$version-linux-$arch.tar.gz"
tar -C "$scratch" -czf "$scratch/$name" bunny-doctor
# Exercise the extracted download away from the checkout and any user settings.
mkdir "$scratch/extracted"
tar -C "$scratch/extracted" -xzf "$scratch/$name"
(
    cd "$scratch/extracted"
    export HOME="$scratch/test-home"
    cli=./bunny-doctor/bunny-doctor
    [[ $("$cli" --version) == "$version" ]]
    "$cli" --help
    "$cli" init <<'INPUT'
Offline test
https://www.doctolib.de/test/booking/availabilities?placeId=practice-1&motiveIds%5B%5D=2&agenda_ids%5B%5D=3




n
INPUT
    "$cli" status
    test -s "$HOME/.config/migs-doctolib/config.json"
)
mv -f "$scratch/$name" "$out/$name"
