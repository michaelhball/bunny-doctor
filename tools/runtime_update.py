"""Check or update the pinned stable macOS CPython distribution."""
import argparse
import json
from pathlib import Path
import re
import sys
from urllib.request import urlopen

LOCK = Path(__file__).resolve().parents[1] / "macos/runtime.json"
RELEASE = "https://api.github.com/repos/astral-sh/python-build-standalone/releases/latest"


def latest():
    with urlopen(RELEASE, timeout=30) as response:
        data = json.load(response)
    tag = data["tag_name"]
    if not re.fullmatch(r"[0-9]{8}", tag):
        raise ValueError("Unexpected release tag.")
    versions = {}
    for asset in data["assets"]:
        match = re.fullmatch(r"cpython-(3\.\d+\.\d+)\+" + tag +
                             r"-(aarch64|x86_64)-apple-darwin-install_only_stripped\.tar\.gz", asset["name"])
        if match:
            digest = asset.get("digest") or ""
            if not re.fullmatch("sha256:[a-f0-9]{64}", digest):
                raise ValueError("Missing release digest.")
            version, arch = match.groups()
            versions.setdefault(version, {})[arch] = digest.removeprefix("sha256:")
    version = max(versions, key=lambda v: tuple(map(int, v.split("."))))
    if versions[version].keys() != {"aarch64", "x86_64"}:
        raise ValueError("Expected both Mac architectures.")
    return dict(release=tag, python=version, sha256=versions[version])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--update", action="store_true")
    args = parser.parse_args()
    current = latest()
    if current == json.loads(LOCK.read_text()):
        print("Bundled runtime matches the latest stable upstream release.")
    elif args.update:
        LOCK.write_text(json.dumps(current, indent=2) + "\n")
    else:
        sys.exit("New upstream runtime available. Run python3 tools/runtime_update.py --update and review the diff.")
