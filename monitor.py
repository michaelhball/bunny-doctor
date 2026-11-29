#!/usr/bin/env python3
"""Configure, check or watch one appointment search locally."""
import argparse
from contextlib import contextmanager
from datetime import date, datetime
from email.message import EmailMessage
import fcntl
import hashlib
import json
import os
from pathlib import Path
import smtplib
import ssl
import stat
import subprocess
import sys
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode

from availability import ENDPOINT, calendar_filters, display_zone, matching_slots, minimum_notice

DEFAULT_CONFIG = Path.home() / ".config/migs-doctolib/config.json"


def ensure_private_directory(directory):
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = directory.lstat()
    if (not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid()
            or info.st_mode & 0o022):
        raise ValueError(f"Use a directory you own that others cannot write to: {directory}")


def load(path):
    # Inspect the opened file before reading SMTP settings from it.
    with open(path, opener=lambda name, flags: os.open(name, flags | os.O_NOFOLLOW | os.O_NONBLOCK)) as src:
        info = os.fstat(src.fileno())
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid()
                or info.st_mode & 0o022):
            raise ValueError(f"Expected a regular file you own without shared write permissions: {path}")
        return json.load(src)


def save(path, data):
    ensure_private_directory(path.parent)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as temp:
        try:
            json.dump(data, temp, indent=2, ensure_ascii=False)
            temp.write("\n")
            temp.close()
            os.replace(temp.name, path)
        finally:
            Path(temp.name).unlink(missing_ok=True)


def configure(path):
    if path.exists():
        raise ValueError(f"Config already exists at {path}. Edit it or use --config with another path.")
    name = input("Name for appointment alerts: ").strip() or "Doctolib"
    print("In Doctolib, choose your doctor, location, insurance, patient status and visit reason.")
    booking = input("URL of the booking page showing dates: ").strip()
    request = input("Public availabilities.json request URL (Enter to infer from booking page): ").strip()
    filters = calendar_filters(booking, request)
    start = input("First date YYYY-MM-DD (Enter for a rolling window): ").strip()
    period = None
    days = 14
    if start:
        period = {"start": start, "end": input("Last date YYYY-MM-DD (inclusive): ").strip()}
    else:
        days = int(input("How many days ahead? [14]: ").strip() or "14")
    notice = int(input("Minimum notice in calendar days (0 today, 1 tomorrow) [0]: ").strip() or "0")
    config = dict(name=name, booking_url=booking, filters=filters, timezone="local",
                  window_days=days, date_range=period, min_notice_days=notice, excluded_dates=[], before_date=None,
                  interval_minutes=15, alert_mode="earlier", campaign="first-search",
                  desktop=sys.platform == "darwin", email=None)
    validate(config)
    with lock(path):
        if path.exists():
            raise ValueError("Another setup already created this configuration.")
        save(path, config)
    print(f"Saved {path}. Calendar filters: {json.dumps(filters)}")
    if input("Set up email and send yourself a test message now? [y/N]: ").strip().lower() in ("y", "yes"):
        setup_email(path)
    print("Run check for one lookup, or watch for continuous monitoring.")


def validate(c):
    if type(c["window_days"]) is not int or c["window_days"] < 1:
        raise ValueError("window_days must be a positive integer.")
    if type(c["interval_minutes"]) is not int or c["interval_minutes"] < 1:
        raise ValueError("interval_minutes must be a positive integer.")
    if c["alert_mode"] not in ("earlier", "all_new"):
        raise ValueError("Choose earlier or all_new for alert_mode.")
    if type(c.get("include_today", True)) is not bool or type(c["desktop"]) is not bool:
        raise ValueError("include_today and desktop must be JSON booleans.")
    if c["desktop"] and sys.platform != "darwin":
        raise ValueError("Desktop alerts require macOS. Set desktop to false for console or email alerts.")
    if period := c.get("date_range"):
        if date.fromisoformat(period["start"]) > date.fromisoformat(period["end"]):
            raise ValueError("date_range.start must be on or before date_range.end.")
    calendar_filters(c["booking_url"], ENDPOINT + "?" + urlencode(c["filters"]))
    display_zone(c)
    minimum_notice(c)
    if email := c.get("email"):
        for key in ("host", "username", "to"):
            if not email.get(key):
                raise ValueError("Email requires host, username and to.")


def private_dir(path):
    return path.parent / (".migs-doctolib-" + path.name)


@contextmanager
def lock(path):
    directory = private_dir(path)
    ensure_private_directory(path.parent)
    ensure_private_directory(directory)
    directory.chmod(0o700)
    with (directory / "run.lock").open("a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield


def keychain_service(email):
    return "migs-doctolib-smtp:" + email["host"]


def setup_email(path):
    load(path)  # Require a configured profile before starting.
    host = input("SMTP host [smtp.gmail.com]: ").strip() or "smtp.gmail.com"
    port = int(input("Implicit TLS port [465]: ").strip() or "465")
    username = input("SMTP username / sender email: ").strip()
    recipient = input(f"Send alerts to [{username}]: ").strip() or username
    if not username or not recipient:
        raise ValueError("Email addresses are required.")
    email = dict(host=host, port=port, username=username, to=recipient)
    if not os.getenv("MIGS_DOCTOLIB_SMTP_PASSWORD"):
        if sys.platform != "darwin":
            raise ValueError("Set MIGS_DOCTOLIB_SMTP_PASSWORD in your environment and rerun setup-email.")
        print("For Gmail, enable 2-Step Verification and create an app password at")
        print("https://myaccount.google.com/apppasswords (enter it without spaces).")
        print("macOS Keychain will prompt for your SMTP password.")
        subprocess.run(["/usr/bin/security", "add-generic-password", "-U", "-s",
                        keychain_service(email), "-a", username, "-w"], check=True)
    deliver({"email": email, "desktop": False}, "migs-doctolib email test",
            "Your appointment monitor can send alerts to this address.")
    with lock(path):
        config = load(path)
        config["email"] = email
        save(path, config)
    print(f"Test email accepted by {host}. Email alerts enabled for {recipient}.")


def deliver(c, subject, message, *, smtp_password=None):
    if c["desktop"]:
        script = """on run args
display notification (item 2 of args) with title (item 1 of args)
end run"""
        try:
            subprocess.run(["/usr/bin/osascript", "-e", script, subject, message.split("\n")[0]],
                           check=True, timeout=15)
        except (OSError, subprocess.SubprocessError) as error:
            if not c.get("email"):
                raise
            print(f"Desktop notification failed: {error}", file=sys.stderr)
    if email := c.get("email"):
        password = smtp_password if smtp_password is not None else os.environ.get("MIGS_DOCTOLIB_SMTP_PASSWORD")
        if not password and smtp_password is None and sys.platform == "darwin":
            found = subprocess.run(["/usr/bin/security", "find-generic-password", "-s",
                                    keychain_service(email), "-a", email["username"], "-w"],
                                   capture_output=True, text=True, timeout=15)
            if found.returncode == 0:
                password = found.stdout.rstrip("\n")
        if not password:
            raise ValueError("Set MIGS_DOCTOLIB_SMTP_PASSWORD or configure the macOS Keychain item.")
        mail = EmailMessage()
        mail["From"] = email.get("from", email["username"])
        mail["To"] = email["to"]
        mail["Subject"] = subject
        mail.set_content(message)
        with smtplib.SMTP_SSL(email["host"], email.get("port", 465), timeout=25,
                              context=ssl.create_default_context()) as server:
            server.login(email["username"], password)
            server.send_message(mail)
    print(subject + "\n" + message, flush=True)


def new_slots(c, slots, state):
    if c["alert_mode"] == "earlier":
        best = state.get("earliest")
        return slots[:1] if slots and (best is None or slots[0] < best) else []
    seen = set(state.get("seen", []))
    return [slot for slot in slots if slot not in seen]


def failure_category(error):
    if isinstance(error, HTTPError):
        return "calendar"
    if isinstance(error, (TimeoutError, ConnectionError, URLError)):
        return "connection"
    if isinstance(error, smtplib.SMTPException):
        return "email"
    return "checker"


def check(path, c, notify=None):
    notify = deliver if notify is None else notify
    with lock(path):
        state_file = private_dir(path) / "state.json"
        state = load(state_file) if state_file.exists() else {}
        identity = [c[k] for k in ("booking_url", "filters", "alert_mode", "campaign")]
        key = hashlib.sha256(json.dumps(identity, sort_keys=True).encode()).hexdigest()
        if state.get("key") != key:
            state = {"key": key}
        checked = datetime.now().astimezone(display_zone(c)).isoformat()
        try:
            slots = [s.isoformat() for s in matching_slots(c)]
            state.update(last_success=checked)
            fresh = new_slots(c, slots, state)
            if fresh:
                zone = display_zone(c)
                times = [datetime.fromisoformat(s).astimezone(zone).strftime("%a %d %b %Y %H:%M %Z")
                         for s in fresh]
                notify(c, f"Appointment available · {c['name']}", "\n".join([*times, c["booking_url"]]))
                state["earliest"] = min(fresh)
            if c["alert_mode"] == "all_new":
                # Expired slots cannot reappear as future appointments.
                state["seen"] = sorted(s for s in set(state.get("seen", [])) | set(fresh)
                                       if datetime.fromisoformat(s) > datetime.now().astimezone())
            if c.get("health_alerts") and state.get("incident_reported"):
                try:
                    notify(c, f"Monitoring restored · {c['name']}", "The latest check succeeded.")
                    state.pop("incident_reported")
                except Exception:
                    print("Could not deliver the recovery notice.", file=sys.stderr)
            state.update(consecutive_failures=0, failure_kind=None)
            state.update(status="ok", checked_at=checked, matching_slots=len(slots), error=None)
            print(f"{checked}  {len(slots)} matching slot(s), {len(fresh)} new alert(s)", flush=True)
        except Exception as error:
            detail = "SMTP server rejected the request." if isinstance(error, smtplib.SMTPResponseException) else str(error)
            state.update(status="error", checked_at=checked, error=detail,
                         consecutive_failures=state.get("consecutive_failures", 0) + 1,
                         failure_kind=failure_category(error))
            state.pop("matching_slots", None)
            print(f"{checked}  Check failed: {detail}", file=sys.stderr, flush=True)
            if (c.get("health_alerts") and state["consecutive_failures"] >= 2
                    and not state.get("incident_reported")):
                try:
                    notify(c, f"Appointment monitor error · {c['name']}",
                            f"{detail}\nLast successful lookup: {state.get('last_success', 'none')}\n{c['booking_url']}")
                    state["incident_reported"] = True
                except Exception as delivery_error:
                    print(f"Error notification failed: {delivery_error}", file=sys.stderr)
            save(state_file, state)
            return False
        save(state_file, state)
        return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    parser.add_argument("command", choices=["init", "setup-email", "check", "watch", "status"])
    args = parser.parse_args()
    path = args.config.expanduser().absolute()
    ensure_private_directory(path.parent)
    if args.command == "init":
        configure(path)
        return 0
    if args.command == "setup-email":
        setup_email(path)
        return 0
    if args.command == "status":
        state = private_dir(path) / "state.json"
        if state.exists():
            data = load(state)
            zone = display_zone(load(path))
            for key in ("checked_at", "last_success", "earliest"):
                if data.get(key):
                    data[key] = datetime.fromisoformat(data[key]).astimezone(zone).isoformat()
            if "seen" in data:
                data["seen"] = [datetime.fromisoformat(s).astimezone(zone).isoformat() for s in data["seen"]]
            print(json.dumps(data, indent=2))
        else:
            print("No checks recorded.")
        return 0
    while True:
        config = load(path)
        validate(config)
        ok = check(path, config)
        if args.command == "check":
            return 0 if ok else 1
        time.sleep(config["interval_minutes"] * 60)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
