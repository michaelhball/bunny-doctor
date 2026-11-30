"""Sign the bundled Python runtime and Sparkle helpers before the outer app."""
from pathlib import Path
import subprocess
import sys

# Thin and universal Mach-O files in either byte order.
MACH_O = {bytes.fromhex(word) for word in (
    "cffaedfe", "feedfacf", "cefaedfe", "feedface",
    "cafebabe", "bebafeca", "cafebabf", "bfbafeca")}


def sign_bundle(app, identity):
    sign = ["codesign", "--force", "--sign", identity]
    if identity != "-":
        sign.extend(["--options", "runtime", "--timestamp"])
    for path in sorted((app / "Contents/Resources/python").rglob("*")):
        if path.is_symlink() or not path.is_file():
            continue
        with path.open("rb") as stream:
            if stream.read(4) not in MACH_O:
                continue
        subprocess.run([*sign, path], check=True)

    framework = app / "Contents/Frameworks/Sparkle.framework"
    helpers = framework / "Versions/Current"
    subprocess.run([*sign, "--preserve-metadata=entitlements", helpers / "XPCServices/Downloader.xpc"], check=True)
    for component in ("XPCServices/Installer.xpc", "Autoupdate", "Updater.app"):
        subprocess.run([*sign, helpers / component], check=True)
    subprocess.run([*sign, framework], check=True)
    subprocess.run([*sign, app], check=True)
    subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)


if __name__ == "__main__":
    sign_bundle(Path(sys.argv[1]), "-")
