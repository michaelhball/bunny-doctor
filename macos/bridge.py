"""JSON pipe between the menu app and the shared checker. One request per process."""
import contextlib
import io
import json
from pathlib import Path
import subprocess
import sys
from uuid import UUID

sys.path.insert(0, str(Path(__file__).resolve().parent))

import monitor
from availability import IncompleteCalendar, calendar_filters, resolve_calendar


def perform(request):
    profile = request["profile"]
    if request["command"] == "resolve":
        link = resolve_calendar(profile["bookingURL"], request["calendarRequests"], request["displayedURL"])
        return {"ok": True, "availabilityURL": link}
    identifier = str(UUID(profile["id"]))
    root = Path.home() / "Library/Application Support/Migs Doctolib"
    path = root / (identifier + ".json")
    c = dict(name=profile["name"], booking_url=profile["bookingURL"],
             timezone="local", window_days=profile["days"], desktop=False,
             min_notice_days=profile["notice"], interval_minutes=profile["interval"],
             campaign=profile["campaign"], alert_mode="earlier", email=None)
    c["filters"] = calendar_filters(c["booking_url"], profile.get("availabilityURL"))
    if profile["fixed"]:
        c["date_range"] = {"start": profile["startDate"], "end": profile["endDate"]}
    if profile["mail"]:
        c["email"] = dict(host=profile["host"], port=profile["port"],
                          username=profile["username"], to=profile["recipient"])
    monitor.validate(c)
    command = request["command"]
    if command == "validate":
        return {"ok": True}
    if command == "email":
        if not c["email"]:
            raise ValueError("Enable email and enter your SMTP settings.")
        monitor.deliver(c, "Appointment monitor email test", "Your email alerts are ready.",
                        smtp_password=request.get("password", ""))
        return {"ok": True}
    if command != "check":
        raise ValueError("Unknown app command.")
    app = Path(__file__).resolve().parents[2] / "MacOS" / "AppointmentWatch"

    def notify(config, title, message):
        event = dict(title=title, message=message.splitlines()[0], profile=identifier)
        desktop = subprocess.run([str(app), "--notify"], input=json.dumps(event), text=True,
                                 capture_output=True, timeout=20)
        if desktop.returncode and not config.get("email"):
            raise RuntimeError("Enable Appointment Watch notifications in System Settings or configure email.")
        if config.get("email"):
            monitor.deliver(config, title, message, smtp_password=request.get("password", ""))

    ok = monitor.check(path, c, notify)
    state = monitor.load(monitor.private_dir(path) / "state.json")
    return {"ok": ok, "kind": state.get("failure_kind"), "failures": state["consecutive_failures"], "message": state.get("error") or
            f"{state['matching_slots']} matching appointment(s)"}


if __name__ == "__main__":
    try:
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            result = perform(json.load(sys.stdin))
    except IncompleteCalendar as error:
        result = {"ok": False, "kind": "incomplete", "message": str(error)}
    except Exception as error:
        result = {"ok": False, "message": str(error)}
    print(json.dumps(result))
