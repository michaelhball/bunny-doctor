# migs-doctolib

Get a local alert when an appointment opens with a doctor you choose on Doctolib Germany. By default the monitor looks 14 days ahead, includes same-day cancellations, and alerts again only when a strictly earlier time appears. You book the appointment yourself on Doctolib.

## Set up your first search

You need Python 3.10 or newer on macOS or Linux. The monitor uses the Python standard library. From this repository, run:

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
  "include_today": true,
  "excluded_dates": [],
  "before_date": null,
  "timezone": "Europe/Berlin",
  "interval_minutes": 15,
  "alert_mode": "earlier",
  "campaign": "first-search"
}
```

- **Fixed dates** — Set `date_range` to an object such as `{"start": "2027-01-04", "end": "2027-01-15"}`. Both days are included. A fixed range takes precedence over `window_days`.
- **Already have an appointment?** Set `before_date` to its date to exclude that day and everything after it. Use `excluded_dates` for days you cannot attend.
- **Alert policy** — `earlier` remembers the earliest time already reported in the current search. `all_new` reports each newly seen future time once. Change `campaign` to a fresh name to start a new search with fresh alert history.
- **Several doctors** — Use a separate config for each. Pass the same path to every command for that search, e.g. `python3 monitor.py --config ~/.config/migs-doctolib/second.json init` and `python3 mac_service.py --config ~/.config/migs-doctolib/second.json start`.
- **Status** — `monitor.py status` shows the last check and last successful retrieval. A 403, rate limit or malformed response means availability is unknown. The checker reports failures and retries at the configured interval. Repeated error notifications are limited to one per six hours after successful delivery.
- **Local data** — Config, logs and alert history may reveal medical appointments. Keep configs outside the checkout. Each config has a private sibling directory named `.migs-doctolib-<config filename>` for state and logs. SMTP credentials are read from Keychain or the process environment.

Run the offline test suite with `python3 -m unittest -v`.
