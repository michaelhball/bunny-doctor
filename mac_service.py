"""Manage a per-profile macOS LaunchAgent for the appointment checker."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import subprocess
import sys

from monitor import DEFAULT_CONFIG, load, private_dir, validate


def definition(config, interval):
    suffix = hashlib.sha256(str(config).encode()).hexdigest()[:16]
    logs = private_dir(config)
    return {
        "Label": "local.migs-doctolib." + suffix,
        "ProgramArguments": [sys.executable, str(Path(__file__).with_name("monitor.py").resolve()),
                             "--config", str(config), "check"],
        "StartInterval": interval * 60,
        "RunAtLoad": True,
        "StandardOutPath": str(logs / "monitor.log"),
        "StandardErrorPath": str(logs / "errors.log"),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    parser.add_argument("action", choices=["start", "stop", "status"])
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("This scheduler requires macOS. Use monitor.py watch on Linux.")
    path = args.config.expanduser().resolve()
    job = definition(path, 15)
    domain = f"gui/{os.getuid()}"
    target = domain + "/" + job["Label"]
    plist = Path.home() / "Library/LaunchAgents" / (job["Label"] + ".plist")
    if args.action == "status":
        return subprocess.run(["launchctl", "print", target]).returncode
    active = subprocess.run(["launchctl", "print", target], capture_output=True).returncode == 0
    if args.action == "stop":
        subprocess.run(["launchctl", "disable", target], check=True)
        if active:
            subprocess.run(["launchctl", "bootout", target], check=True)
        print("Stopped. Your configuration and notification history are saved.")
        return 0
    config = load(path)
    validate(config)
    job = definition(path, config["interval_minutes"])
    private_dir(path).mkdir(mode=0o700, parents=True, exist_ok=True)
    plist.parent.mkdir(parents=True, exist_ok=True)
    if active:
        subprocess.run(["launchctl", "bootout", target], check=True)
    plist.write_bytes(plistlib.dumps(job))
    subprocess.run(["launchctl", "enable", target], check=True)
    subprocess.run(["launchctl", "bootstrap", domain, str(plist)], check=True)
    print(f"Scheduled every {config['interval_minutes']} minutes. Logs: {private_dir(path)}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
