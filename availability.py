"""Read public calendar availability on Doctolib Germany."""
import json
import re
from datetime import date, datetime, time, timedelta, timezone
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlencode, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener
from zoneinfo import ZoneInfo

ENDPOINT = "https://www.doctolib.de/availabilities.json"


MAX_CALENDAR_BYTES = 2 * 1024 * 1024


class CalendarRedirectHandler(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        # Calendar lookups have a fixed origin and path.
        return None


def public_url(url):
    if url != url.strip() or any(ord(char) < 32 or ord(char) == 127 for char in url):
        raise ValueError("The booking URL must not contain whitespace or control characters.")
    parts = urlsplit(url)
    if (parts.scheme != "https" or parts.netloc != "www.doctolib.de"
            or parts.fragment):
        raise ValueError("Use a public https://www.doctolib.de URL.")
    return parts


def calendar_filters(booking_url, availability_url=None):
    page = public_url(booking_url)
    if not page.path.endswith("/booking/availabilities"):
        raise ValueError("Copy the booking page where you can select a date.")
    if availability_url:
        source = public_url(availability_url)
        if source.path != "/availabilities.json":
            raise ValueError("Expected the public availabilities.json request.")
        query = parse_qs(source.query)
        params = {key: ",".join(values) for key, values in query.items()
                  if key not in {"start_date", "limit"}}
        extra = params.keys() - {"practice_ids", "agenda_ids", "visit_motive_ids",
                                  "insurance_sector", "telehealth", "new_patient"}
        if extra:
            raise ValueError("Unsupported availability parameters: " + ", ".join(sorted(extra)))
    else:
        query = parse_qs(page.query)

        def values(*keys):
            for key in keys:
                if key in query:
                    return ",".join(query[key])
            return ""

        params = {
            "practice_ids": values("placeId", "pid").removeprefix("practice-"),
            "agenda_ids": values("agenda_ids[]", "agendaIds[]", "agendaIds", "agenda_ids"),
            "visit_motive_ids": values("motiveIds[]", "vmids[]", "visit_motive_ids"),
            "insurance_sector": values("insuranceSector", "insurance_sector", "patient_insurance_sector"),
        }
        for key, alias in [("new_patient", "isNewPatient"), ("telehealth", "telehealth")]:
            if value := values(key, alias):
                params[key] = value
        params = {k: v for k, v in params.items() if v}
    required = ["agenda_ids", "visit_motive_ids"]
    if not availability_url or "practice_ids" in params:
        required.append("practice_ids")
    for key in required:
        if not re.fullmatch(r"[0-9]+(,[0-9]+)*", params.get(key, "")):
            raise ValueError(f"Missing or invalid {key}. Supply the calendar's public availability URL.")
    return params


def fetch_window(params, start, days):
    query = urlencode({**params, "start_date": start.isoformat(), "limit": max(2, days)})
    request = Request(ENDPOINT + "?" + query, headers={
        "Accept": "application/json", "User-Agent": "migs-doctolib/1.0"})
    try:
        with build_opener(CalendarRedirectHandler()).open(request, timeout=25) as response:
            body = response.read(MAX_CALENDAR_BYTES + 1)
            if len(body) > MAX_CALENDAR_BYTES:
                raise ValueError("Doctolib calendar response exceeded the size limit.")
            return json.loads(body)
    except HTTPError as error:
        error.close()
        if error.code in (403, 429):
            raise RuntimeError(f"Doctolib returned HTTP {error.code}. Availability is unknown.") from error
        raise


def matching_slots(config, now=None):
    zone = ZoneInfo(config.get("timezone", "Europe/Berlin"))
    now = datetime.now(zone) if now is None else now.astimezone(zone)
    start = now.date() if config["include_today"] else now.date() + timedelta(days=1)
    if period := config.get("date_range"):
        start = max(start, date.fromisoformat(period["start"]))
        cutoff = datetime.combine(date.fromisoformat(period["end"]), time.max, zone)
    else:
        cutoff = now + timedelta(days=config["window_days"])
    excluded = {date.fromisoformat(item) for item in config.get("excluded_dates", [])}
    if before := config.get("before_date"):
        cutoff = min(cutoff, datetime.combine(date.fromisoformat(before), datetime.min.time(), zone))
        excluded.add(date.fromisoformat(before))
    slots = set()
    while start <= cutoff.date():
        days = min(15, (cutoff.date() - start).days + 1)
        payload = fetch_window(config["filters"], start, days)
        if not isinstance(payload, dict) or not isinstance(payload.get("availabilities"), list):
            raise ValueError("Calendar response is missing its availability list.")
        for day in payload["availabilities"]:
            day_date = date.fromisoformat(day["date"])
            if not isinstance(day["slots"], list):
                raise ValueError("Invalid calendar slots.")
            for raw in day["slots"]:
                slot = datetime.fromisoformat(raw.replace("Z", "+00:00"))
                if slot.tzinfo is None:
                    raise ValueError("Calendar timestamp has no timezone.")
                local_date = slot.astimezone(zone).date()
                if (local_date == day_date and start <= local_date < start + timedelta(days=days)
                        and local_date not in excluded and now < slot <= cutoff):
                    slots.add(slot.astimezone(timezone.utc))
        start += timedelta(days=days)
    return sorted(slots)
