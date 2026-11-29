"""Manage a per-profile macOS LaunchAgent for the appointment checker."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

from monitor import DEFAULT_CONFIG, ensure_private_directory, load, private_dir, validate


def definition(config, interval):
    suffix = hashlib.sha256(str(config).encode()).hexdigest()[:16]
    logs = private_dir(config)
    return {
        "Label": "local.migs-doctolib." + suffix,
        "ProgramArguments": [sys.executable, str(Path(__file__).with_name("monitor.py").resolve()),
                             "--config", str(config), "check"],
        "StartInterval": interval * 60,
        "RunAtLoad": True,
        "Umask": 0o077,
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
    path = args.config.expanduser().absolute()
    job = definition(path, 15)
    domain = f"gui/{os.getuid()}"
    target = domain + "/" + job["Label"]
    plist = Path.home() / "Library/LaunchAgents" / (job["Label"] + ".plist")
    if args.action == "status":
        return subprocess.run(["/bin/launchctl", "print", target]).returncode
    active = subprocess.run(["/bin/launchctl", "print", target], capture_output=True).returncode == 0
    if args.action == "stop":
        subprocess.run(["/bin/launchctl", "disable", target], check=True)
        if active:
            subprocess.run(["/bin/launchctl", "bootout", target], check=True)
        print("Stopped. Your configuration and notification history are saved.")
        return 0
    ensure_private_directory(path.parent)
    config = load(path)
    validate(config)
    job = definition(path, config["interval_minutes"])
    ensure_private_directory(private_dir(path))
    private_dir(path).chmod(0o700)
    ensure_private_directory(plist.parent)
    if active:
        subprocess.run(["/bin/launchctl", "bootout", target], check=True)
    with tempfile.NamedTemporaryFile(dir=plist.parent, delete=False) as temp:
        try:
            plistlib.dump(job, temp)
            temp.close()
            os.replace(temp.name, plist)
        finally:
            Path(temp.name).unlink(missing_ok=True)
    subprocess.run(["/bin/launchctl", "enable", target], check=True)
    subprocess.run(["/bin/launchctl", "bootstrap", domain, str(plist)], check=True)
    print(f"Scheduled every {config['interval_minutes']} minutes. Logs: {private_dir(path)}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
