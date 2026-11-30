# bunny-doctor security

Report vulnerabilities privately through [GitHub Security Advisories](https://github.com/michaelhball/bunny-doctor/security/advisories/new). Include the affected version, platform and observed behavior. Remove appointment links, medical information and credentials from attachments.

The checker reads a public Doctolib Germany calendar over HTTPS. A denied request records an error and leaves availability unknown. Configurations, local status, notifications and emails can reveal appointment details. Store profiles in a directory owned by your account. Only use SMTP settings you trust. Email uses certificate-verified TLS and macOS credentials are retrieved from the login Keychain.

The CLI uses the Python standard library. Keep your Python interpreter and its TLS library on a supported patch release. CI tests supported Python branches. Dependabot checks commit-pinned GitHub Actions weekly; GitHub also runs CodeQL and secret scanning.

The menu app stores doctor profiles and status under the current account’s private `~/Library/Application Support/Migs Doctolib` directory. Its calendar picker uses a temporary WebKit browsing session. Optional issue drafts include a fixed error category and a count. Review changes before submitting a public issue.

The Mac and Linux builds pin the bundled Python distribution and SHA-256 for each architecture. A weekly workflow checks the pin against upstream. Run `python3 tools/runtime_update.py --update` and review all four hashes when updating it. Public release builds require Developer ID signing, successful Apple notarization, and Gatekeeper verification on the signing Mac. Development builds use an ad-hoc signature. See the [release guide](macos/RELEASING.md).

## Privacy and support

Calendar checks send the selected calendar filters and date range to Doctolib Germany. A calendar link can contain information about a doctor, visit reason, insurance or patient status. The Mac app strips known patient UUID parameters when saving a booking link. Treat the saved link and search configuration as personal information.

macOS notifications can show appointment details according to your notification preview settings. If you enable email, your chosen SMTP provider receives the alert text, booking link and recipient address. Mac update checks contact GitHub for the release feed and, when applicable, the app download. You can turn off automatic checks in Settings.

For a setup question or a recurring failure, use a fictional doctor and remove booking URLs, patient identifiers, email addresses and credentials from screenshots and logs. The Mac app lets you review a suggested issue before submitting it. [Project issues](https://github.com/michaelhball/bunny-doctor/issues)
