#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
target="${1:?target triple}"
destination="${2:?absolute destination directory}"
archive="$(mktemp)"
trap 'rm -f "$archive"' EXIT
read -r release version checksum < <(python3 -c 'import json,sys; d=json.load(open("tools/runtime.json")); print(d["release"],d["python"],d["sha256"][sys.argv[1]])' "$target")
asset="cpython-${version}%2B${release}-${target}-install_only_stripped.tar.gz"
curl --connect-timeout 15 --max-time 300 --retry 2 --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
  "https://github.com/astral-sh/python-build-standalone/releases/download/$release/$asset" -o "$archive"
echo "$checksum  $archive" | shasum -a 256 -c -
tar xzf "$archive" -C "$destination"
# The app never installs packages. Exclude pip and its vendored dependency tree.
stdlib="$destination/python/lib/python${version%.*}"
rm -rf "$stdlib"/site-packages/pip "$stdlib"/site-packages/pip-*.dist-info "$stdlib/ensurepip"
rm -f "$destination/python/bin"/pip*
