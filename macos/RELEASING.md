# Releasing bunny-doctor

The [Mac and Linux builds workflow](https://github.com/michaelhball/bunny-doctor/actions/workflows/build.yml) builds the macOS menu bar app for Apple Silicon and Intel and the Linux CLI for ARM64 and x86-64 on native runners. All four jobs verify the pinned Python runtime digest, run the checker tests with that runtime and exercise the packaged application. The Linux jobs extract the finished archive and run offline setup and status. Tag builds check the package version against the tag. Branches, pull requests and 0.0.x tags build and test without uploading packages. Public release tags start at v0.1.0.

## Build locally

Install Xcode command line tools and Python 3.11 or newer. From the repository root, run `macos/build.sh`. The archive for the current Mac appears in `dist/`. Unzip it and drag **bunny doctor** to Applications. The app includes its own Python runtime.

On a GNU/Linux x86-64 or ARM64 machine, run `linux/build.sh` from the repository root. The versioned CLI archive appears in `dist/`. It contains the launcher, checker and Python runtime.

## Mac update signing

The builds embed Sparkle 2 and the public Ed25519 key from `macos/Info.plist`. The matching private key belongs to the login Keychain account `io.github.michaelhball.bunny-doctor.updates` on the signing Mac. Back up that key securely for recovery and restore it on a replacement signing Mac before preparing a release. See [Sparkle’s key management instructions](https://sparkle-project.org/documentation/#3-segue-for-security-concerns). The release command checks the public key before generating feeds.

Each Mac build uses its own `releases/latest/download/appcast-ARCH.xml` feed. The release command signs and verifies both the notarized ZIP and its feed. Keep the build number increasing across public releases so Sparkle can select the newer build. Publish both feeds together with their corresponding ZIPs as the latest stable GitHub release. Drafts stay private until publication. The menu shows the installed version and build. Sparkle checks and downloads automatically by default, and users can turn this off or check manually. Local 0.0.x builds can receive the first public update.

## Prepare a public release

1. Set `CFBundleShortVersionString` in `macos/Info.plist` to the new three-part version and increment `CFBundleVersion`. Commit and push the change to main. For the first public release, version 0.1.0, run `git tag -a v0.1.0 -m "bunny-doctor 0.1.0"` on that commit, then `git push origin v0.1.0`.
2. In **Actions → Mac and Linux builds**, open the **tag push** run and copy the numeric ID from its URL once all four builds succeed.
3. On the signing Mac, use an Apple Developer ID Application certificate with its private key. Store notarization credentials with `xcrun notarytool store-credentials`. Install GitHub CLI and authenticate as a release maintainer. Keep the certificate and notarization credentials in the macOS Keychain.
4. Check out the tag in a clean checkout. Supply the identity and Keychain profile names, using your own values. Run these commands in a POSIX shell such as zsh.

```sh
export DEVELOPER_ID_APPLICATION='Developer ID Application: Your Name (TEAMID)'
export NOTARY_KEYCHAIN_PROFILE='bunny-doctor'
python3 macos/release.py v0.1.0 123456789
```

The command checks the workflow, tag and commit, downloads the four CI artifacts, signs the two Mac apps with the hardened runtime, and submits both to Apple. After Apple accepts both, it staples and verifies the tickets and checks Gatekeeper acceptance. A GitHub release draft contains both Mac ZIPs, both signed appcast XML files, both Linux tarballs and `SHA256SUMS.txt`. Local copies are under `dist/v0.1.0/`. A signing or notarization failure stops the process before it creates the draft.

5. Review the draft notes. On a clean Mac for each architecture, download the relevant ZIP, drag the app into Applications, and open it through Finder. Check the displayed version, calendar picker and notification permission flow. Publish the reviewed draft in GitHub Releases. Existing Sparkle-enabled installs can update through the menu’s **Update to…** action. For older installs, quit the app and replace it in Applications. Configs and credentials are stored separately.

Apple documents the certificate and notarization setup in its [distribution guide](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) and [notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).
