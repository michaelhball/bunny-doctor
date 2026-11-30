# <picture><img src=".github/bunny-stethoscope.svg" width="48" height="48" align="absmiddle" alt=""></picture> <picture><img src=".github/bunny-wordmark.svg" width="194" height="37" align="absmiddle" alt="bunny doctor"></picture>

<!-- Brand color: the README wordmark and the macOS websitePurple accent follow $purple in mhsb/app/static/scss/_vars.scss (#686DE0). Update both when the website accent changes. -->

<picture><img src=".github/bunny-wordmark.svg" width="100" height="19" align="texttop" alt="bunny doctor"></picture> checks for openings with a doctor you choose on Doctolib Germany. You can run it from the <picture><img src=".github/bunny-wordmark.svg" width="100" height="19" align="texttop" alt="bunny doctor"></picture> menu bar app on macOS or from the command line on Linux. By default the monitor looks 14 days ahead, includes same-day cancellations, and alerts again only when a strictly earlier time appears. You book the appointment yourself on Doctolib.

## Mac menu bar app

<picture><img src=".github/bunny-wordmark.svg" width="100" height="19" align="texttop" alt="bunny doctor"></picture> runs on macOS 13 or later. For a published version, download the ZIP for your Mac from [Releases](https://github.com/michaelhball/bunny-doctor/releases), unzip it and drag the app to Applications. Choose **arm64** for an Apple chip and **x86_64** for Intel. Until the first notarized release is published, developers can build locally with `macos/build.sh`. [Build and release guide](macos/RELEASING.md)

1. Open <picture><img src=".github/bunny-wordmark.svg" width="100" height="19" align="texttop" alt="bunny doctor"></picture> **→ Create a config**. In the browser where you use Doctolib, open your doctor’s profile, start booking and answer the location, insurance, patient status and visit reason questions. When you reach the calendar, before picking a time, press **⌘L**, then **⌘C**. Paste that full address into **Booking link**, including its query string. If the address omits the doctor’s calendar ID, **Save config** opens the dates page and looks for its matching public calendar request. Complete any booking questions shown there. Use **Paste** beside the field or press **⌘V**. Expand **Example with Dr Moreau** to see what it looks like. Alternatively, use **Choose calendar…** to make the same selections in the app’s separate browser, then click **Use this calendar**.
2. Give the config a name. Pick a rolling window or fixed dates, the earliest day you can attend and how frequently to check. The defaults are today through the next 14 days, checked every 15 minutes. Dates and alerts follow the Mac’s local timezone.
3. Choose **Email me as well** if you want appointment emails. Enter the SMTP details and choose **Test email and save**. The password is stored in your login Keychain. Otherwise, **Save config** and allow macOS notifications when you start monitoring.
4. Select **Start monitoring**. Add more doctors with **+**. Pause a config after booking and start it again whenever you need a fresh search. The app checks while open and the Mac is awake. Enable **Open at login** if you want it to resume automatically.

Click the bunny stethoscope icon in the menu bar to see each search’s status. A green dot means the last check succeeded. A red dot means it failed. Open the search’s submenu for guidance. Monitoring retries automatically. After two consecutive failures unrelated to connectivity, the submenu and Settings offer a GitHub report for you to review. Connection failures show a reminder to check your internet. The draft includes the latest error summary, category, count and app version. Recognized errors include details such as an HTTP status code. Unrecognized errors use a generic summary to keep personal data out of the public issue. You review and submit it yourself. A successful check clears the failure count.

The menu shows the installed version and the result of the latest update check. When a compatible release is available, choose **Update to…** to install it. **Automatic Updates** is on by default. Sparkle can download a signed update in the background and install it when you quit. Open **Settings** to change this preference or check manually.

For details on local storage, email delivery and what to include in a support request, see [Privacy and support](SECURITY.md#privacy-and-support).

## Linux CLI download

Starting with the first public release (v0.1.0), [Releases](https://github.com/michaelhball/bunny-doctor/releases) includes a standalone CLI for GNU/Linux. Run `uname -m` to choose **x86_64** (Intel/AMD) or **aarch64** (ARM64). The archive includes Python. Keep the extracted directory together. The packaged builds target glibc-based distributions and are tested on Ubuntu 24.04 with system CA certificates and timezone data installed.

For example, on x86-64 with version 0.1.0:

```sh
tar -xzf bunny-doctor-v0.1.0-linux-x86_64.tar.gz
cd bunny-doctor
./bunny-doctor init
./bunny-doctor check
./bunny-doctor watch
```

Use `./bunny-doctor` in place of `python3 monitor.py` in the instructions below. The same configs, email setup and alert history work with either entry point. To upgrade, stop the running checker, extract the new version into a fresh directory, and start that copy. Your settings stay under your home directory.

## Command-line setup from source

You need Python 3.11 or newer on macOS or Linux. The monitor uses the Python standard library. From this repository, run:

```sh
python3 monitor.py init
```

1. Open your doctor's profile at www.doctolib.de. Go through the normal booking questions. Choose your location, insurance (statutory or private), new or existing patient status, visit type and, where offered, doctor or language.
2. Stop on the page showing available dates. Copy that page's URL into the setup wizard. A profile link alone does not identify which appointments you can book.
3. If that URL contains the doctor’s agenda, practice and visit-reason IDs, the wizard can infer the filters. For the closest match to the website, or when an ID is missing, open the browser's developer tools, select **Network**, reload the dates page, and select the public **availabilities.json** request. Copy its **Request URL** into the wizard. Copy only the URL. Cookies, credentials and browser sessions are unnecessary. If the wizard reports a missing field, rerun it with the request URL. When the calendar contains several doctors, select your doctor before copying.
4. Enter both dates for a fixed inclusive search, or press Enter and choose a rolling number of days. Give the search a recognizable name for notifications.
5. Choose whether to set up email. Then run a first lookup and compare its result with the booking page.

```sh
python3 monitor.py check
python3 monitor.py status
```

The wizard prints the calendar filters and the private config file's location (default `~/.config/migs-doctolib/config.json`). The availability endpoint is an unofficial interface. The website may encode eligibility in its booking flow and selected agendas instead of sending a separate insurance or patient-status parameter. If you change insurance, doctor, patient status or visit reason, repeat the booking flow and initialize a fresh profile using the resulting URLs. Always confirm eligibility on the booking page.

## Email alerts

Choose email during setup, or run `python3 monitor.py setup-email` later. The wizard asks for your SMTP server, username and destination address. It sends a test email and enables email alerts after the server accepts it.

For Gmail, use `smtp.gmail.com`, port `465`, and your full Gmail address as the username. Enable 2-Step Verification and create an app password for the monitor. Google Workspace policies or Advanced Protection can restrict this option. [Google's app-password instructions](https://support.google.com/accounts/answer/185833) · [Create an app password](https://myaccount.google.com/apppasswords)

On macOS, type the app password without spaces at the Keychain prompt. The scheduled checker reads it from your login Keychain. If macOS requests Keychain access, approve it for the checker to deliver mail while you are away. On Linux, supply the SMTP password in the environment as `MIGS_DOCTOLIB_SMTP_PASSWORD` for both setup and the running process. Other mail providers must support SMTP authentication over implicit TLS. Edit the config and set `email` to `null` to turn email off.

## Run locally

On macOS, start the background checker after the first successful lookup:

```sh
python3 mac_service.py start
python3 mac_service.py status
python3 mac_service.py stop
```

The LaunchAgent checks at login and every 15 minutes while your Mac is awake and you are logged in. `stop` unloads the agent and disables future launches. Run `start` again after moving the repository or changing the interval. macOS desktop notifications are enabled by default. Allow them in System Settings if prompted. The email contains the booking link.

On Linux, or to keep the process in a terminal on macOS:

```sh
python3 monitor.py watch
```

Leave the process running. Ctrl-C stops it. Linux defaults to console notifications; configure email for unattended alerts.

## Adjust your settings

Edit your profile JSON. This example shows the scheduling fields only:

```json
{
  "window_days": 14,
  "date_range": null,
  "min_notice_days": 0,
  "excluded_dates": [],
  "before_date": null,
  "timezone": "local",
  "interval_minutes": 15,
  "alert_mode": "earlier",
  "campaign": "first-search"
}
```

- **Minimum notice** — Set `min_notice_days` to 0 for today, 1 for tomorrow or 2 for the day after tomorrow, using local calendar days. Older configs with only `include_today` retain their behavior. The default timezone follows the computer. Existing explicit IANA timezone settings are also supported.
- **Fixed dates** — Set `date_range` to an object such as `{"start": "2027-01-04", "end": "2027-01-15"}`. Both days are included. A fixed range takes precedence over `window_days`.
- **Already have an appointment?** Set `before_date` to its date to exclude that day and everything after it. Use `excluded_dates` for days you cannot attend.
- **Alert policy** — `earlier` remembers the earliest time already reported in the current search. `all_new` reports each newly seen future time once. Change `campaign` to a fresh name to start a new search with fresh alert history.
- **Several doctors** — Use a separate config for each. Pass the same path to every command for that search, e.g. `python3 monitor.py --config ~/.config/migs-doctolib/second.json init` and `python3 mac_service.py --config ~/.config/migs-doctolib/second.json start`.
- **Status** — `monitor.py status` shows the last check and last successful retrieval. A 403, rate limit or malformed response means availability is unknown. The checker reports failures and retries at the configured interval. The CLI defaults to silent health checks. Set `health_alerts` to `true` to receive a notice after two consecutive failures and a recovery notice when a later check succeeds.
- **Local data** — Config, logs and alert history may reveal medical appointments. Keep configs outside the checkout. Each config has a private sibling directory named `.migs-doctolib-<config filename>` for state and logs. SMTP credentials are read from Keychain or the process environment.

Run the offline test suite with `python3 -m unittest -v`.
