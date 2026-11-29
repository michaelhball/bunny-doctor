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


class IncompleteCalendar(ValueError):
    """A valid dates page needs its public calendar request to identify the selection."""


def booking_filters(booking_url):
    page = public_url(booking_url)
    if not page.path.endswith("/booking/availabilities"):
        raise ValueError("Start booking with your doctor. When you reach the dates page, copy its full address, including the booking selections.")
    booking_query = parse_qs(page.query)
    def values(*keys):
        for key in keys:
            if key in booking_query:
                return ",".join(booking_query[key])
        return ""

    return {
        "practice_ids": values("placeId", "pid").removeprefix("practice-"),
        "agenda_ids": values("agenda_ids[]", "agendaIds[]", "agendaIds", "agenda_ids"),
        "visit_motive_ids": values("motiveIds[]", "vmids[]", "visit_motive_ids"),
        "insurance_sector": values("insuranceSector", "insurance_sector", "patient_insurance_sector"),
        "new_patient": values("new_patient", "isNewPatient"),
        "telehealth": values("telehealth"),
    }


def calendar_filters(booking_url, availability_url=None):
    selected = booking_filters(booking_url)
    if availability_url:
        source = public_url(availability_url)
        if source.path != "/availabilities.json":
            raise ValueError("Expected the public availabilities.json request.")
        query = parse_qs(source.query)
        params = {key: ",".join(items) for key, items in query.items()
                  if key not in {"start_date", "limit"}}
        if params.keys() - selected.keys():
            raise ValueError("Unsupported fields in the calendar request URL.")
        for key, value in params.items():
            if selected[key] and set(value.split(",")) != set(selected[key].split(",")):
                raise ValueError(f"The chosen calendar and request disagree on {key}. Select the calendar again.")
    else:
        params = {k: v for k, v in selected.items() if v}
    required = ["agenda_ids", "visit_motive_ids"]
    if not availability_url or "practice_ids" in params:
        required.append("practice_ids")
    for key in required:
        if not availability_url and not params.get(key):
            raise IncompleteCalendar(f"The dates-page link omits {key}. Use the public request from the same calendar.")
        if not re.fullmatch(r"[0-9]+(,[0-9]+)*", params.get(key, "")):
            raise ValueError(f"Missing or invalid {key}. Copy the complete dates-page address or supply "
                             "the availabilities.json request URL from the same calendar.")
    return params


def resolve_calendar(booking_url, requests, displayed_url=None):
    """Return a reusable public request for one unambiguous calendar selection."""
    direct = None
    if displayed_url:
        original = booking_filters(booking_url)
        displayed = booking_filters(displayed_url)
        if public_url(booking_url).path != public_url(displayed_url).path or any(
                value and set(value.split(",")) != set(displayed[key].split(","))
                for key, value in original.items()):
            raise ValueError("Choose the same doctor, visit and booking options as in the pasted link.")
        # Some dates pages include the agenda ID directly after the user selects a visit.
        try:
            direct = calendar_filters(displayed_url)
        except IncompleteCalendar:
            pass
    matches = set()
    for candidate in requests:
        try:
            params = calendar_filters(booking_url, candidate)
            if displayed_url:
                calendar_filters(displayed_url, candidate)
        except ValueError:
            continue
        # Ignore window dates, query ordering and the ordering of comma-separated IDs.
        canonical = sorted((key, ",".join(sorted(value.split(",")))) for key, value in params.items())
        matches.add(ENDPOINT + "?" + urlencode(canonical))
    if len(matches) == 1:
        return matches.pop()
    if matches:
        raise ValueError("Several calendars matched. Select one doctor and visit reason, then reload the dates page.")
    if direct:
        return ENDPOINT + "?" + urlencode(direct)
    calendar_filters(booking_url)  # A self-contained link also works without a captured request.
    return ""


def fetch_window(params, start, days):
    query = urlencode({**params, "start_date": start.isoformat(), "limit": max(2, days)})
    request = Request(ENDPOINT + "?" + query, headers={
        "Accept": "application/json", "User-Agent": "bunny-doctor/1.0"})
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


def display_zone(config):
    name = config.get("timezone", "local")
    return None if name == "local" else ZoneInfo(name)


def minimum_notice(config):
    if "min_notice_days" in config:
        days = config["min_notice_days"]
        if type(days) is not int or days < 0:
            raise ValueError("Minimum notice must be a nonnegative whole number of days.")
        return days
    return 0 if config.get("include_today", True) else 1


def matching_slots(config, now=None):
    zone = display_zone(config)
    now = (now or datetime.now(timezone.utc)).astimezone(zone)
    # Use the OS timezone at each target date, including future DST transitions.
    def wall_time(value):
        return value.replace(tzinfo=zone).astimezone(timezone.utc) if zone else value.astimezone(timezone.utc)

    earliest_day = now.date() + timedelta(days=minimum_notice(config))
    if period := config.get("date_range"):
        earliest_day = max(earliest_day, date.fromisoformat(period["start"]))
        cutoff = wall_time(datetime.combine(date.fromisoformat(period["end"]), time.max))
    else:
        cutoff = wall_time(now.replace(tzinfo=None) + timedelta(days=config["window_days"]))
    excluded = {date.fromisoformat(item) for item in config.get("excluded_dates", [])}
    if before := config.get("before_date"):
        end_day = date.fromisoformat(before)
        cutoff = min(cutoff, wall_time(datetime.combine(end_day, time.min)))
        excluded.add(end_day)
    earliest = max(now.astimezone(timezone.utc), wall_time(datetime.combine(earliest_day, time.min)))
    if earliest > cutoff:
        return []
    # Doctolib Germany indexes requests by the practice's calendar date.
    practice_zone = ZoneInfo("Europe/Berlin")
    start = earliest.astimezone(practice_zone).date()
    end = cutoff.astimezone(practice_zone).date()
    slots = set()
    while start <= end:
        days = min(15, (end - start).days + 1)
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
                instant = slot.astimezone(timezone.utc)
                if (start <= day_date < start + timedelta(days=days)
                        and instant.astimezone(practice_zone).date() == day_date
                        and earliest <= instant <= cutoff and instant > now.astimezone(timezone.utc)
                        and instant.astimezone(zone).date() not in excluded):
                    slots.add(instant)
        start += timedelta(days=days)
    return sorted(slots)
