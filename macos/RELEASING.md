# Releasing bunny doctor

The first public release ships through GitHub. macOS users get a Developer ID–signed, notarized ZIP with Sparkle updates. Linux users get a bundled CLI. Keep development builds at 0.0.x until the maintainer chooses to publish 0.1.0.

The [Mac and Linux builds workflow](https://github.com/michaelhball/bunny-doctor/actions/workflows/build.yml) builds the macOS menu bar app for Apple Silicon and Intel and the Linux CLI for ARM64 and x86-64 on native runners. All four jobs verify the pinned Python runtime digest, run the checker tests with that runtime and exercise the packaged application. The Linux jobs extract the finished archive and run offline setup and status. Tag builds check the package version against the tag. Branches, pull requests and 0.0.x tags build and test without uploading packages. Public release tags start at v0.1.0.

## Build locally

Install Xcode command line tools and Python 3.11 or newer. From the repository root, run `macos/build.sh`. The archive for the current Mac appears in `dist/`. Unzip it and drag **bunny doctor** to Applications. The app includes its own Python runtime.

On a GNU/Linux x86-64 or ARM64 machine, run `linux/build.sh` from the repository root. The versioned CLI archive appears in `dist/`. It contains the launcher, checker and Python runtime.

## App artwork

The approved bunny-and-stethoscope artwork is in [AppIcon.svg](AppIcon.svg). The build copies the approved [AppIcon.icns](AppIcon.icns) into the app. The ten individual [PNG exports](AppIcon.iconset) come from that exact icon bundle. Each of the 16, 32, 128, 256 and 512 point sizes has a standard and Retina image. The largest is a reusable [1024 × 1024 PNG](AppIcon.iconset/icon_512x512@2x.png). The menu bar uses its own monochrome [PDF template](MenuBarIcon.pdf) so macOS can tint it for the active appearance. [Apple’s iconset reference](https://developer.apple.com/library/archive/documentation/GraphicsAnimation/Conceptual/HighResolutionOSX/Optimizing/Optimizing.html)

When changing the artwork, edit the SVG and run `tools/render-mac-icons.sh` with librsvg’s `rsvg-convert` installed. The script writes candidates to `dist/AppIcon.iconset/`. Review the small icons at actual size and the 1024 px image against the master, then assemble the new bundle with `iconutil -c icns dist/AppIcon.iconset -o dist/AppIcon.icns`. Inspect it in Finder before replacing `macos/AppIcon.icns`. Refresh the exported PNGs with `iconutil -c iconset macos/AppIcon.icns -o macos/AppIcon.iconset` and commit the SVG, compiled icon and exports together. Normal builds ship the approved bundle byte for byte.

## Set up the signing Mac after enrollment

1. On the Mac that will sign releases, create a certificate signing request in **Keychain Access → Certificate Assistant → Request a Certificate From a Certificate Authority**. Save it to disk. As Account Holder, open **Certificates → +**, choose **Developer ID Application**, upload the request, download the certificate and double-click it. In **My Certificates**, expand the certificate and confirm it has a private key. Back up the identity privately as an encrypted `.p12`. [Apple certificate portal](https://developer.apple.com/account/resources/certificates/list) · [Certificate request instructions](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request/) · [Developer ID guide](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)
2. Copy your Team ID from the membership page. Generate an app-specific password for notarization and enter it at the secure prompt below. Substitute your Apple Account email and Team ID. The command validates the credentials with Apple and stores them in your Keychain. [Membership details](https://developer.apple.com/account/) · [App-specific passwords](https://support.apple.com/en-us/102654)

   ```sh
   xcrun notarytool store-credentials bunny-doctor --apple-id 'you@example.com' --team-id 'YOURTEAMID'
   ```

3. Run `security find-identity -v -p codesigning` and copy the full Developer ID Application name. Set the two variables below in zsh on the signing Mac. Confirm GitHub CLI is signed in to an account with release access, then run the credential checks. This step can run before tagging a version.

   ```sh
   export DEVELOPER_ID_APPLICATION='Developer ID Application: Your Name (YOURTEAMID)'
   export NOTARY_KEYCHAIN_PROFILE='bunny-doctor'
   gh auth status
   python3 macos/release.py --preflight
   ```

The preflight checks that the identity is valid locally, asks Apple for notarization history with the saved profile, and compares the Sparkle Keychain public key to the one in the app. It does not submit a build or create a release. If you move to a new signing Mac, restore the certificate with its private key and the Sparkle key, then recreate the notarization profile. Keep private keys and credentials in the Keychain and encrypted backups.

## Mac update signing

The builds embed Sparkle 2 and the public Ed25519 key from `macos/Info.plist`. The matching private key belongs to the login Keychain account `io.github.michaelhball.bunny-doctor.updates` on the signing Mac. Back up that key securely for recovery and restore it on a replacement signing Mac before preparing a release. See [Sparkle’s key management instructions](https://sparkle-project.org/documentation/#3-segue-for-security-concerns). The release command checks the public key before generating feeds.

Each Mac build uses its own `releases/latest/download/appcast-ARCH.xml` feed. The release command signs and verifies both the notarized ZIP and its feed. Keep the build number increasing across public releases so Sparkle can select the newer build. Publish both feeds together with their corresponding ZIPs as the latest stable GitHub release. Drafts stay private until publication. The menu shows the installed version and build. Sparkle checks and downloads automatically by default, and users can turn this off or check manually. Local 0.0.x builds can receive the first public update.

## Prepare a public release

1. Set `CFBundleShortVersionString` in `macos/Info.plist` to the new three-part version and increment `CFBundleVersion`. Commit and push the change to main. For the first public release, version 0.1.0, run `git tag -a v0.1.0 -m "bunny-doctor 0.1.0"` on that commit, then `git push origin v0.1.0`.
2. In **Actions → Mac and Linux builds**, open the **tag push** run and copy the numeric ID from its URL once all four builds succeed.
3. On the configured signing Mac, check out the exact tag in a clean checkout. With the identity and profile set as above, run the following command, replacing the example number with the tag run ID.

   ```sh
   python3 macos/release.py v0.1.0 123456789
   ```

The command checks the workflow, tag and commit, downloads the four CI artifacts, signs the two Mac apps with the hardened runtime, and submits both to Apple. After Apple accepts both, it staples and verifies the tickets and checks Gatekeeper acceptance. A GitHub release draft contains both Mac ZIPs, both signed appcast XML files, both Linux tarballs and `SHA256SUMS.txt`. Local copies are under `dist/v0.1.0/`. A signing or notarization failure stops the process before it creates the draft.

The first draft uses the [prepared 0.1.0 release notes](../releases/v0.1.0.md). Later versions use generated notes unless a matching file exists under `releases/`.

4. Review the draft notes and confirm all seven assets are present. On a clean Mac for each architecture, download the relevant ZIP, drag the app into Applications, and open it through Finder. Check the displayed version, calendar picker and notification permission flow. Publish the reviewed draft as the latest stable release in GitHub Releases. Once its feeds are public, use a separate macOS user account to upgrade a preview installation with a paused test config. Confirm the version changes and the config stays paused. Existing Sparkle-enabled installs can update through the menu’s **Update to…** action. For older installs, quit the app and replace it in Applications. Configs and credentials are stored separately.

Apple documents the certificate and notarization setup in its [distribution guide](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) and [notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

## If notarization fails

Use the submission ID printed by the release command to fetch Apple’s diagnostic log on the signing Mac. The entries identify the failing bundle or executable. Correct the signing or packaging issue and rehearse the corrected build before preparing a replacement release. [Apple’s notarization troubleshooting guide](https://developer.apple.com/documentation/security/resolving-common-notarization-issues)

```sh
xcrun notarytool log SUBMISSION_ID --keychain-profile bunny-doctor
```

A Mac App Store edition would need its own sandboxed build, store-managed updates, listing and App Review submission. Those steps belong to a separate distribution route. [Mac App Store distribution rules](https://developer.apple.com/app-store/review/guidelines/#software-requirements)
