"""Prepare a Mac and Linux draft release from the successful tagged build."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

from sign_bundle import sign_bundle

ROOT = Path(__file__).resolve().parents[1]
REPO = "michaelhball/bunny-doctor"
MAC_ARCHITECTURES = {"ARM64": "arm64", "X64": "x86_64"}
SPARKLE_ACCOUNT = "io.github.michaelhball.bunny-doctor.updates"


def run(*args, **kwargs):
    return subprocess.run(args, cwd=ROOT, check=True, **kwargs)


def read(*args):
    return run(*args, capture_output=True, text=True).stdout.strip()


def verify_run(tag, run_id):
    info = json.loads(read("gh", "run", "view", run_id, "-R", REPO, "--json",
                           "headSha,headBranch,event,status,conclusion,workflowDatabaseId"))
    workflow_id = read("gh", "api", f"repos/{REPO}/actions/workflows/build.yml", "--jq", ".id")
    commit = read("git", "rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}")
    remote = read("gh", "api", f"repos/{REPO}/commits/{tag}", "--jq", ".sha")
    if (remote != commit or str(info["workflowDatabaseId"]) != workflow_id or info["status"] != "completed"
            or info["conclusion"] != "success" or info["event"] != "push"
            or info["headBranch"] != tag or info["headSha"] != commit
            or commit != read("git", "rev-parse", "HEAD")):
        sys.exit("Use the successful Mac and Linux build run for the tag checked out locally.")


def sign_and_notarize(archive, arch, tag, identity, profile, work, output):
    folder = work / arch
    folder.mkdir()
    run("ditto", "-x", "-k", archive, folder)
    app = folder / "bunny doctor.app"
    with (app / "Contents/Info.plist").open("rb") as stream:
        meta = plistlib.load(stream)
    if ("v" + meta["CFBundleShortVersionString"] != tag or
            meta["CFBundleIdentifier"] != "io.github.michaelhball.migs-doctolib"):
        sys.exit(f"Unexpected bundle identity/version in {archive.name}.")
    run("lipo", "-verify_arch", arch, app / "Contents/MacOS/AppointmentWatch")
    run("codesign", "--verify", "--strict", "--deep", app)
    sign_bundle(app, identity)
    details = run("codesign", "--display", "--verbose=4", app, capture_output=True, text=True).stderr
    if "Authority=Developer ID Application:" not in details:
        sys.exit("A Developer ID Application signature is required.")
    if os.uname().machine == arch:
        run(app / "Contents/MacOS/AppointmentWatch", "--smoke-test")
    submission = folder / "submission.zip"
    run("ditto", "-c", "-k", "--keepParent", app, submission)
    result = json.loads(read("xcrun", "notarytool", "submit", submission,
                             "--keychain-profile", profile, "--wait", "--output-format", "json"))
    if result["status"] != "Accepted":
        sys.exit(f"Apple notarization {result['status']} for {arch}. Submission ID {result['id']}.")
    run("xcrun", "stapler", "staple", app)
    run("xcrun", "stapler", "validate", app)
    run("spctl", "--assess", "--type", "execute", app)
    final = output / f"bunny-doctor-{tag}-{arch}.zip"
    run("ditto", "-c", "-k", "--keepParent", app, final)
    return final


def create_update_feed(archive, arch, tag, sdk, work, output):
    app = work / arch / "bunny doctor.app"
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    base = f"https://github.com/{REPO}/releases"
    feed = output / f"appcast-{arch}.xml"
    if (info["SUPublicEDKey"] != read(sdk / "bin/generate_keys", "--account", SPARKLE_ACCOUNT, "-p")
            or info["SUFeedURL"] != f"{base}/latest/download/{feed.name}"
            or not info.get("SURequireSignedFeed") or not info.get("SUVerifyUpdateBeforeExtraction")):
        sys.exit(f"The signing key or feed configuration does not match the {arch} build.")

    # Sparkle must see only this CPU's ZIP, even though both builds share a version.
    staging = work / arch / "update"
    staging.mkdir()
    shutil.copyfile(archive, staging / archive.name)
    run(sdk / "bin/generate_appcast", "--account", SPARKLE_ACCOUNT, "--maximum-deltas", "0",
        "--download-url-prefix", f"{base}/download/{tag}/", "--link", f"{base}/tag/{tag}",
        "-o", feed, staging)
    run(sdk / "bin/sign_update", "--account", SPARKLE_ACCOUNT, "--verify", feed)
    namespace = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
    item = ET.parse(feed).find("./channel/item")
    enclosure = item.find("enclosure") if item is not None else None
    if (enclosure is None or enclosure.get("url") != f"{base}/download/{tag}/{archive.name}"
            or item.findtext(namespace + "version") != info["CFBundleVersion"]
            or item.findtext(namespace + "shortVersionString") != tag[1:]
            or enclosure.get("length") != str(archive.stat().st_size)):
        sys.exit(f"Invalid update entry in {feed.name}.")
    run(sdk / "bin/sign_update", "--account", SPARKLE_ACCOUNT, "--verify", archive,
        enclosure.attrib[namespace + "edSignature"])
    return feed


def check_signing_setup(identity, profile, sdk):
    identities = read("security", "find-identity", "-v", "-p", "codesigning")
    names = re.findall(r'^\s*\d+\) ([0-9A-Fa-f]{40}) "(Developer ID Application: [^"]+)"', identities, re.M)
    if not any(identity == name or identity.upper() == fingerprint.upper() for fingerprint, name in names):
        sys.exit("Install the Developer ID Application certificate with its private key, then set DEVELOPER_ID_APPLICATION to its exact name or SHA-1 fingerprint.")
    run("xcrun", "notarytool", "history", "--keychain-profile", profile, "--output-format", "json",
        stdout=subprocess.DEVNULL)
    with (ROOT / "macos/Info.plist").open("rb") as stream:
        expected_key = plistlib.load(stream)["SUPublicEDKey"]
    if expected_key != read(sdk / "bin/generate_keys", "--account", SPARKLE_ACCOUNT, "-p"):
        sys.exit("Restore the matching Sparkle key on the signing Mac.")
    print("Developer ID identity, notarization credentials and Sparkle public key verified.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preflight", action="store_true", help="Check signing credentials without a tag, submission or draft")
    parser.add_argument("tag", nargs="?", help="Version tag, e.g. v0.1.0")
    parser.add_argument("run_id", nargs="?", help="GitHub Actions run ID of the tagged Mac and Linux build")
    args = parser.parse_args()
    if args.preflight and (args.tag or args.run_id):
        parser.error("--preflight runs without a tag or run ID.")
    if not args.preflight and (not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", args.tag or "") or not (args.run_id or "").isdecimal()):
        parser.error("Expected a vMAJOR.MINOR.PATCH tag and numeric run ID.")
    if args.tag and args.tag.startswith("v0.0."):
        parser.error("0.0.x is for local testing. Public releases start at v0.1.0.")
    identity = os.environ.get("DEVELOPER_ID_APPLICATION")
    profile = os.environ.get("NOTARY_KEYCHAIN_PROFILE")
    if not identity or not profile:
        parser.error("Set DEVELOPER_ID_APPLICATION and NOTARY_KEYCHAIN_PROFILE on the signing Mac.")
    if not all(shutil.which(x) for x in ("gh", "codesign", "xcrun", "spctl", "ditto", "lipo")):
        parser.error("Run on a Mac with Xcode command line tools and GitHub CLI installed.")
    with tempfile.TemporaryDirectory() as temp:
        work = Path(temp)
        sdk = work / "sparkle"
        run(ROOT / "tools/fetch-sparkle.sh", sdk)
        check_signing_setup(identity, profile, sdk)
        if args.preflight:
            return
        verify_run(args.tag, args.run_id)
        output = ROOT / "dist" / args.tag
        output.mkdir(parents=True, exist_ok=True)
        files = []
        for artifact, arch in (("ARM64", "aarch64"), ("X64", "x86_64")):
            dest = work / f"Linux-{artifact}"
            run("gh", "run", "download", args.run_id, "-R", REPO,
                "--name", f"bunny-doctor-Linux-{artifact}", "--dir", dest)
            name = f"bunny-doctor-{args.tag}-linux-{arch}.tar.gz"
            shutil.copyfile(dest / name, output / name)
            files.append(output / name)
        for artifact, arch in MAC_ARCHITECTURES.items():
            dest = work / artifact
            run("gh", "run", "download", args.run_id, "-R", REPO,
                "--name", f"bunny-doctor-{artifact}", "--dir", dest)
            archive = sign_and_notarize(dest / f"bunny-doctor-{arch}.zip", arch, args.tag,
                                        identity, profile, work, output)
            files.extend([archive, create_update_feed(archive, arch, args.tag, sdk, work, output)])
        names = [path.name for path in files]
        sums = subprocess.check_output(["shasum", "-a", "256", *names], cwd=output)
        checksum_file = output / "SHA256SUMS.txt"
        checksum_file.write_bytes(sums)
        notes = ROOT / "releases" / f"{args.tag}.md"
        notes_args = ["--notes-file", notes] if notes.is_file() else ["--generate-notes"]
        run("gh", "release", "create", args.tag, "-R", REPO, "--verify-tag", "--draft",
            "--title", f"bunny doctor {args.tag}", *notes_args,
            *(output / name for name in names), checksum_file)


if __name__ == "__main__":
    main()
