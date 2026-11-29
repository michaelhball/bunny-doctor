import io
import json
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from datetime import date, datetime
from pathlib import Path
from unittest.mock import patch

import availability as api
import mac_service
import monitor

BOOKING = ("https://www.doctolib.de/test/booking/availabilities?placeId=practice-1"
           "&motiveIds%5B%5D=2&agenda_ids%5B%5D=3&insuranceSector=private&isNewPatient=true")
PUBLIC = api.ENDPOINT + "?visit_motive_ids=2&agenda_ids=3&practice_ids=1&insurance_sector=private&limit=7"


class MonitorTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name) / "config.json"
        self.enterContextCompat(redirect_stdout(io.StringIO()))
        self.enterContextCompat(redirect_stderr(io.StringIO()))
        with patch("builtins.input", side_effect=["Clinic", BOOKING, PUBLIC, "", "", "", "n"]):
            monitor.configure(self.path)
        self.c = monitor.load(self.path)
        self.assertEqual(self.c["timezone"], "local")
        self.c["timezone"] = "Europe/Berlin"

    def enterContextCompat(self, context):
        context.__enter__()
        self.addCleanup(context.__exit__, None, None, None)

    def test_capture_filters_for_different_insurance(self):
        self.assertEqual(api.calendar_filters(BOOKING)["new_patient"], "true")
        self.assertEqual(api.calendar_filters(BOOKING.replace("private", "public"))["insurance_sector"], "public")
        self.assertNotIn("limit", self.c["filters"])
        self.assertNotIn("practice_ids", api.calendar_filters(BOOKING, PUBLIC.replace("&practice_ids=1","")))
        with self.assertRaises(ValueError):
            api.calendar_filters(BOOKING.split("&agenda_ids")[0])
        with self.assertRaises(ValueError):
            api.calendar_filters(BOOKING, PUBLIC + "&token=example")

    def test_resolve_incomplete_calendar_from_its_public_requests(self):
        booking = BOOKING.replace("&agenda_ids%5B%5D=3", "")
        with self.assertRaises(api.IncompleteCalendar):
            api.resolve_calendar(booking, [])
        matched = api.resolve_calendar(booking, [PUBLIC.replace("visit_motive_ids=2", "visit_motive_ids=99"),
                                                PUBLIC, PUBLIC.replace("limit=7", "limit=8")])
        self.assertEqual(api.calendar_filters(booking, matched), api.calendar_filters(BOOKING, PUBLIC))
        with self.assertRaisesRegex(ValueError, "Several calendars"):
            api.resolve_calendar(booking, [PUBLIC, PUBLIC.replace("agenda_ids=3", "agenda_ids=4")])
        with self.assertRaises(api.IncompleteCalendar):
            api.resolve_calendar(booking, [PUBLIC + "&patientUuid=fictional"])
        self.assertEqual(api.resolve_calendar(BOOKING, []), "")
        self.assertEqual(api.calendar_filters(booking, api.resolve_calendar(booking, [], BOOKING)),
                         api.calendar_filters(BOOKING))
        with self.assertRaisesRegex(ValueError, "same doctor"):
            api.resolve_calendar(booking, [PUBLIC], booking.replace("isNewPatient=true", "isNewPatient=false"))
        with self.assertRaisesRegex(ValueError, "same doctor"):
            api.resolve_calendar(booking, [PUBLIC], booking.replace("/test/", "/another-doctor/"))

    def test_fixed_dates_boundaries_and_exclusions(self):
        self.c.update(date_range={"start":"2027-03-28","end":"2027-04-13"},
                      excluded_dates=["2027-03-30"])
        first = {"availabilities":[{"date": d, "slots":[d + "T12:00:00+02:00"]}
                                  for d in ("2027-03-28", "2027-03-30")]}
        second = {"availabilities":[{"date":"2027-04-13","slots":["2027-04-13T23:59:00+02:00"]}]}
        with patch.object(api,"fetch_window", side_effect=[first,second]) as fetch:
            slots = api.matching_slots(self.c,datetime.fromisoformat("2027-03-20T08:00:00+01:00"))
        self.assertEqual(len(slots),2)
        self.assertEqual([c.args[1:] for c in fetch.call_args_list],
                         [(date(2027,3,28),15),(date(2027,4,12),2)])

    def test_rolling_window(self):
        self.c.pop("min_notice_days")
        self.c.update(window_days=1,include_today=False)
        result = {"availabilities":[{"date":"2027-01-05","slots":["2027-01-05T09:00:00+01:00",
                                                                  "2027-01-05T09:01:00+01:00"]}]}
        with patch.object(api,"fetch_window",return_value=result):
            slots=api.matching_slots(self.c,datetime.fromisoformat("2027-01-04T09:00:00+01:00"))
        self.assertEqual(len(slots),1)
        self.assertEqual(slots[0].hour,8)

    def test_minimum_notice_uses_local_midnight(self):
        self.c.update(timezone="America/New_York", min_notice_days=2, window_days=3)
        # Both appointments are on the 5th in Berlin. Only the second is on the 5th locally.
        payload = {"availabilities":[{"date":"2027-02-05", "slots":[
            "2027-02-05T05:55:00+01:00","2027-02-05T06:00:00+01:00"]}]}
        with patch.object(api, "fetch_window", return_value=payload):
            slots = api.matching_slots(self.c, datetime.fromisoformat("2027-02-03T17:00:00-05:00"))
        self.assertEqual([s.hour for s in slots], [5])

    def test_system_timezone_dst_cutoff(self):
        # Start with the desired system timezone even on runtimes without time.tzset.
        if os.environ.get("TZ") != "Europe/Berlin":
            child = subprocess.run([sys.executable, "-B", "-m", "unittest", self.id()],
                                   cwd=Path(__file__).resolve().parent,
                                   env={**os.environ, "TZ": "Europe/Berlin"}, capture_output=True, text=True)
            self.assertEqual(child.returncode, 0, child.stderr)
            return
        self.c.update(timezone="local", min_notice_days=1, window_days=1)
        data = {"availabilities":[{"date":"2027-03-28","slots":[
            "2027-03-28T10:00:00+02:00","2027-03-28T10:30:00+02:00"]}]}
        with patch.object(api, "fetch_window", return_value=data):
            slots = api.matching_slots(self.c, datetime.fromisoformat("2027-03-27T10:00:00+01:00"))
        self.assertEqual(len(slots), 1)

    def test_failed_delivery_retries_and_earlier_only(self):
        a,b=[datetime.fromisoformat(f"2027-01-0{day}T09:00:00+00:00") for day in (5,6)]
        with patch.object(monitor,"matching_slots",side_effect=[[b],[b],[b],[a,b]]), \
                patch.object(monitor,"deliver",side_effect=[OSError("offline"),None,None]) as send:
            self.assertFalse(monitor.check(self.path,self.c))
            for _ in range(3):
                self.assertTrue(monitor.check(self.path,self.c))
            self.assertEqual(send.call_count,3)
        state=monitor.load(monitor.private_dir(self.path)/"state.json")
        self.assertEqual(state["earliest"],a.isoformat())

    def test_invalid_response_is_error(self):
        with patch.object(api,"fetch_window",return_value={"error":"unavailable"}), patch.object(monitor,"deliver"):
            self.assertFalse(monitor.check(self.path,self.c))
        self.assertEqual(monitor.load(monitor.private_dir(self.path)/"state.json")["status"],"error")

    def test_health_policy_and_recovery(self):
        for opt_in in (False, True):
            self.c.update(campaign=str(opt_in), health_alerts=opt_in)
            with patch.object(monitor, "matching_slots", side_effect=[TimeoutError(), TimeoutError(), TimeoutError(), [], []]), patch.object(monitor,"deliver") as send:
                for expected in (0, 1, 1, 2, 2):
                    monitor.check(self.path, self.c)
                    self.assertEqual(send.call_count, expected if opt_in else 0)

    def test_setup_email(self):
        with patch.dict(os.environ, MIGS_DOCTOLIB_SMTP_PASSWORD="unit-test-only"), \
                patch("builtins.input",side_effect=["","","user@example.org",""]), \
                patch("monitor.smtplib.SMTP_SSL") as smtp:
            monitor.setup_email(self.path)
        smtp.return_value.__enter__.return_value.send_message.assert_called_once()
        self.assertEqual(monitor.load(self.path)["email"]["to"], "user@example.org")
        self.assertNotIn("unit-test-only", self.path.read_text())

    def test_network_response_limit(self):
        from unittest.mock import MagicMock
        opener = MagicMock()
        response = opener.open.return_value.__enter__.return_value
        response.read.return_value = b" " * (api.MAX_CALENDAR_BYTES + 1)
        with patch.object(api, "build_opener", return_value=opener), self.assertRaises(ValueError):
            api.fetch_window({}, date.today(), 2)
        response.read.assert_called_once_with(api.MAX_CALENDAR_BYTES + 1)
        self.assertIsNone(api.CalendarRedirectHandler().redirect_request(None, None, 302, "", {}, ""))

    def test_shared_write_permissions_rejected(self):
        self.path.chmod(0o666)
        with self.assertRaises(ValueError):
            monitor.load(self.path)
        self.path.chmod(0o600)
        directory = monitor.private_dir(self.path)
        directory.chmod(0o777)
        with self.assertRaises(ValueError), monitor.lock(self.path):
            pass

    def test_launch_agent(self):
        job=plistlib.loads(plistlib.dumps(mac_service.definition(self.path,15)))
        self.assertEqual(job["ProgramArguments"][-3:],["--config",str(self.path),"check"])
        self.assertEqual(job["StartInterval"],900)
        self.assertNotEqual(job["Label"],mac_service.definition(self.path.with_name("other.json"),15)["Label"])


if __name__ == "__main__":
    unittest.main()
