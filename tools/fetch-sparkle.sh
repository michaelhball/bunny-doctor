#!/bin/bash
set -euo pipefail
dest="${1:?destination directory}"
version=2.10.1
sha256=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
mkdir -p "$dest"
archive=$(mktemp)
trap 'rm -f "$archive"' EXIT
curl --connect-timeout 15 --max-time 180 --retry 2 --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
  "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$archive"
echo "$sha256  $archive" | shasum -a 256 -c - >&2
tar xJf "$archive" -C "$dest"
