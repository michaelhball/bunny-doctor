# Security

Report vulnerabilities privately through [GitHub Security Advisories](https://github.com/michaelhball/migs-doctolib/security/advisories/new). Include the affected version, platform and observed behavior. Remove appointment links, medical information and credentials from attachments.

The checker reads a public Doctolib Germany calendar over HTTPS. A denied request records an error and leaves availability unknown. Configurations, local status, notifications and emails can reveal appointment details. Store profiles in a directory owned by your account. Only use SMTP settings you trust. Email uses certificate-verified TLS and macOS credentials are retrieved from the login Keychain.

The CLI uses the Python standard library. Keep your Python interpreter and its TLS library on a supported patch release. CI tests supported Python branches. Dependabot checks commit-pinned GitHub Actions weekly; GitHub also runs CodeQL and secret scanning.
