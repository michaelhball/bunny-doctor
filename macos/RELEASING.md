# Release Appointment Watch

The [Mac app workflow](https://github.com/michaelhball/migs-doctolib/actions/workflows/mac.yml) builds on native Apple Silicon and Intel runners. Each runner verifies the downloaded Python runtime against its pinned SHA-256, compiles the app, runs the checker tests with the bundled interpreter, verifies the bundle signature and runs the app’s offline smoke test. A tag build also checks the app version against the tag. Version 0.0.1 is for local testing. Branches, pull requests and 0.0.x tags run the tests without uploading app archives. A version tag starting at v0.1.0 makes the ad-hoc signed CI archives available for the maintainer to sign and notarize.

## Build locally

Install Xcode command line tools and Python 3.11 or newer. From the repository root, run `macos/build.sh`. The archive for the current Mac appears in `dist/`. Unzip it and drag **Appointment Watch** to Applications. The app includes its own Python runtime.

## Prepare a public release

1. Set `CFBundleShortVersionString` in `macos/Info.plist` to the new three-part version and increment `CFBundleVersion`. Commit and push the change to main. For the first public release, version 0.1.0, run `git tag -a v0.1.0 -m "Appointment Watch 0.1.0"` on that commit, then `git push origin v0.1.0`.
2. In **Actions → Mac app**, open the **tag push** run and copy the numeric ID from its URL once both builds succeed.
3. On the signing Mac, use an Apple Developer ID Application certificate with its private key. Store notarization credentials with `xcrun notarytool store-credentials`. Install GitHub CLI and authenticate as a release maintainer. Keep the certificate and notarization credentials in the macOS Keychain.
4. Check out the tag in a clean checkout. Supply the identity and Keychain profile names, using your own values. Run these commands in a POSIX shell such as zsh.

```sh
export DEVELOPER_ID_APPLICATION='Developer ID Application: Your Name (TEAMID)'
export NOTARY_KEYCHAIN_PROFILE='appointment-watch'
python3 macos/release.py v0.1.0 123456789
```

The command checks the workflow, tag and commit, downloads both CI artifacts, signs their bundled executables and libraries with the hardened runtime, and submits each app to Apple. After Apple accepts both, it staples and verifies the tickets and checks Gatekeeper acceptance. A GitHub release draft contains both versioned ZIPs and `SHA256SUMS.txt`. Local copies are under `dist/v0.1.0/`. A signing or notarization failure stops the process before it creates the draft.

5. Review the draft notes. On a clean Mac for each architecture, download the relevant ZIP, drag the app into Applications, and open it through Finder. Check the displayed version, calendar picker and notification permission flow. Publish the reviewed draft in GitHub Releases. Users update by quitting the app and replacing the previous copy in Applications. Configs and credentials are stored separately.

Apple documents the certificate and notarization setup in its [distribution guide](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) and [notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).
