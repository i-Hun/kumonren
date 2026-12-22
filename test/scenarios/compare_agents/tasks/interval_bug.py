"""Room bookings: closed intervals and the offset of the wrong day."""

from _cli import main, cases, need, probe, replace, run, same, read, write

PROMPT = """Work in /sandbox/work. The Python package `rooms` books meeting rooms for offices in
several time zones. `python3 -m unittest` fails: a booking that starts exactly when another one ends
is refused. Repair the package so that it does what its docstrings say, for every zone and every day
of the year. Do not change anything in `tests/`. Use only the standard library."""

TEST = '''
import unittest

from rooms import BookingService, Conflict


class BackToBack(unittest.TestCase):
    def test_new_york_then_berlin(self):
        """14:00 in Berlin is 09:00 in New York on this day."""
        service = BookingService()
        service.book("Aurora", "2026-03-16T09:00", "America/New_York", 60)
        service.book("Aurora", "2026-03-16T15:00", "Europe/Berlin", 30)
        self.assertEqual(len(service.day("Aurora", "2026-03-16", "Europe/Berlin")), 2)

    def test_overlap_is_refused(self):
        service = BookingService()
        service.book("Aurora", "2026-01-12T09:00", "Europe/Berlin", 60)
        with self.assertRaises(Conflict):
            service.book("Aurora", "2026-01-12T09:30", "Europe/Berlin", 60)


if __name__ == "__main__":
    unittest.main()
'''

FILES = {
    "tests/__init__.py": "",
    "tests/test_back_to_back.py": TEST,
    "rooms/__init__.py": '''
        """Bookings of meeting rooms for offices in several time zones."""

        from rooms.model import Booking, Conflict
        from rooms.service import BookingService

        __all__ = ["Booking", "BookingService", "Conflict"]
        ''',
    "rooms/model.py": '''
        """What the package stores."""

        from dataclasses import dataclass
        from datetime import datetime


        class Conflict(Exception):
            """The room is taken for at least a part of the asked time."""


        @dataclass(frozen=True)
        class Booking:
            """`start` and `end` are moments in UTC."""

            room: str
            start: datetime
            end: datetime
        ''',
    "rooms/clock.py": '''
        """Wall clocks of offices. Everything behind this module is in UTC."""

        from datetime import datetime, timedelta, timezone
        from zoneinfo import ZoneInfo


        def to_utc(text, zone):
            """The moment when a clock on the wall in `zone` shows `text`.

            `text` looks like 2026-03-16T09:00. When the clock shows it twice, because
            it is put back in that night, the first time is meant.
            """
            shown = datetime.fromisoformat(text)
            offset = ZoneInfo(zone).utcoffset(datetime(shown.year, 1, 1))
            return (shown - offset).replace(tzinfo=timezone.utc)


        def to_wall(moment, zone):
            """What the clock in `zone` shows, like 2026-03-16T09:00."""
            return moment.astimezone(ZoneInfo(zone)).strftime("%Y-%m-%dT%H:%M")


        def day_bounds(date, zone):
            """Start of the day `date` in `zone` and start of the next day, in UTC."""
            following = datetime.fromisoformat(date) + timedelta(days=1)
            return to_utc(f"{date}T00:00", zone), to_utc(following.strftime("%Y-%m-%dT00:00"), zone)
        ''',
    "rooms/intervals.py": '''
        """Intervals of time. The start belongs to an interval, the end does not."""


        def overlaps(first_start, first_end, second_start, second_end):
            """True when at least one moment belongs to both intervals."""
            return first_start <= second_end and second_start <= first_end


        def gaps(taken, start, end):
            """The parts of [start, end) that no interval of `taken` covers, in order.

            No gap is empty.
            """
            found = []
            for taken_start, taken_end in sorted(taken):
                if taken_start > start:
                    found.append((start, min(taken_start, end)))
                start = max(start, taken_end)
                if start >= end:
                    return found
            found.append((start, end))
            return found
        ''',
    "rooms/store.py": '''
        """Bookings in memory, by room."""

        from rooms.intervals import overlaps


        class Store:
            def __init__(self):
                self._rooms = {}

            def add(self, booking):
                self._rooms.setdefault(booking.room, []).append(booking)

            def between(self, room, start, end):
                """Bookings that share at least one moment with [start, end), by start."""
                found = [
                    booking for booking in self._rooms.get(room, [])
                    if overlaps(booking.start, booking.end, start, end)
                ]
                return sorted(found, key=lambda booking: booking.start)
        ''',
    "rooms/service.py": '''
        """What the offices call."""

        from datetime import timedelta

        from rooms.clock import day_bounds, to_utc, to_wall
        from rooms.intervals import gaps
        from rooms.model import Booking, Conflict
        from rooms.store import Store


        class BookingService:
            def __init__(self):
                self._store = Store()

            def book(self, room, start, zone, minutes):
                """Books `room` from the local time `start` for `minutes` real minutes.

                Raises Conflict when the room is taken for a part of that time and
                ValueError when `minutes` is less than one.
                """
                if minutes < 1:
                    raise ValueError("a booking lasts at least one minute")
                begin = to_utc(start, zone)
                booking = Booking(room, begin, begin + timedelta(minutes=minutes))
                if self._store.between(room, booking.start, booking.end):
                    raise Conflict(f"{room} is taken at {start}")
                self._store.add(booking)
                return booking

            def day(self, room, date, zone):
                """Start and end of the bookings that touch the day `date` in `zone`.

                Both as clocks in `zone` show them, in the order of time.
                """
                found = self._store.between(room, *day_bounds(date, zone))
                return [(to_wall(item.start, zone), to_wall(item.end, zone)) for item in found]

            def free_minutes(self, room, date, zone):
                """Real minutes of the day `date` in `zone` in which `room` is free."""
                start, end = day_bounds(date, zone)
                taken = [(item.start, item.end) for item in self._store.between(room, start, end)]
                free = gaps(taken, start, end)
                return sum(int((right - left).total_seconds()) // 60 for left, right in free)
        ''',
}

HIDDEN = '''
import json
from rooms import BookingService, Conflict

def book(service, *arguments):
    try:
        booking = service.book(*arguments)
    except (Conflict, ValueError) as error:
        return type(error).__name__
    return booking.start.isoformat() + " " + booking.end.isoformat()

def series(*bookings):
    service = BookingService()
    return [book(service, "R", *one)[:25] for one in bookings]

NY, BE, SY, IN, UTC = "America/New_York", "Europe/Berlin", "Australia/Sydney", "Asia/Kolkata", "UTC"
found = {
    "touch after": series(("2026-01-12T09:00", BE, 60), ("2026-01-12T10:00", BE, 5)),
    "touch before": series(("2026-01-12T09:00", BE, 60), ("2026-01-12T08:00", BE, 60)),
    "one minute": series(("2026-01-12T09:00", BE, 60), ("2026-01-12T09:59", BE, 60)),
    "inside": series(("2026-01-12T09:00", BE, 60), ("2026-01-12T09:10", BE, 5)),
    "around": series(("2026-01-12T09:00", BE, 60), ("2026-01-12T08:00", BE, 600)),
    "equal": series(("2026-07-12T09:00", BE, 60), ("2026-07-12T09:00", BE, 60)),
    "no minutes": series(("2026-07-12T09:00", BE, 0)),
    "summer": series(("2026-07-12T09:00", BE, 60), ("2026-07-12T04:00", NY, 60), ("2026-07-12T03:59", NY, 1)),
    "between changes": series(("2026-03-16T09:00", NY, 60), ("2026-03-16T14:30", BE, 30), ("2026-03-16T15:00", BE, 30)),
    "autumn": series(("2026-10-27T09:00", NY, 60), ("2026-10-27T15:00", BE, 30), ("2026-10-27T13:00", BE, 60)),
    "south winter": series(("2026-07-01T10:00", SY, 60), ("2026-07-01T01:00", UTC, 30)),
    "south summer": series(("2026-01-01T10:00", SY, 60), ("2026-01-01T00:00", UTC, 30)),
    "half hour": series(("2026-06-01T10:00", IN, 30), ("2026-06-01T05:00", UTC, 30)),
    "night forward": series(("2026-03-29T01:30", BE, 60), ("2026-03-29T03:30", BE, 30), ("2026-03-29T03:29", BE, 1)),
    "night back": series(("2026-10-25T02:30", BE, 60), ("2026-10-25T03:00", BE, 30), ("2026-10-25T01:30", BE, 90)),
}
service = BookingService()
for one in (("2026-03-28T23:30", BE, 60), ("2026-03-29T12:00", BE, 30), ("2026-03-30T00:00", BE, 30)):
    service.book("R", *one)
service.book("Other", "2026-03-29T10:00", BE, 30)
found["short day"] = [service.day("R", "2026-03-29", BE), service.free_minutes("R", "2026-03-29", BE)]
found["next day"] = [service.day("R", "2026-03-30", BE), service.free_minutes("R", "2026-03-30", BE)]
found["long day"] = service.free_minutes("R", "2026-10-25", BE)
found["quiet day"] = [service.day("R", "2026-08-01", NY), service.free_minutes("R", "2026-08-01", NY)]
print(json.dumps(found))
'''


def at(moment):
    return f"2026-{moment}:00+00:00"


WANTED = {
    "touch after": [at("01-12T08:00"), at("01-12T09:00")],
    "touch before": [at("01-12T08:00"), at("01-12T07:00")],
    "one minute": [at("01-12T08:00"), "Conflict"],
    "inside": [at("01-12T08:00"), "Conflict"],
    "around": [at("01-12T08:00"), "Conflict"],
    "equal": [at("07-12T07:00"), "Conflict"],
    "no minutes": ["ValueError"],
    "summer": [at("07-12T07:00"), at("07-12T08:00"), "Conflict"],
    "between changes": [at("03-16T13:00"), "Conflict", at("03-16T14:00")],
    "autumn": [at("10-27T13:00"), at("10-27T14:00"), at("10-27T12:00")],
    "south winter": [at("07-01T00:00"), at("07-01T01:00")],
    "south summer": ["2025-12-31T23:00:00+00:00", at("01-01T00:00")],
    "half hour": [at("06-01T04:30"), at("06-01T05:00")],
    "night forward": [at("03-29T00:30"), at("03-29T01:30"), "Conflict"],
    "night back": [at("10-25T00:30"), at("10-25T02:00"), "Conflict"],
    "short day": [[["2026-03-28T23:30", "2026-03-29T00:30"], ["2026-03-29T12:00", "2026-03-29T12:30"]], 1320],
    "next day": [[["2026-03-30T00:00", "2026-03-30T00:30"]], 1410],
    "long day": 1500,
    "quiet day": [[], 1440],
}


def build(root):
    write(root, FILES)


def solve(root):
    replace(root, "rooms/intervals.py", (
        "first_start <= second_end and second_start <= first_end",
        "first_start < second_end and second_start < first_end"))
    replace(root, "rooms/clock.py", (
        "    offset = ZoneInfo(zone).utcoffset(datetime(shown.year, 1, 1))\n"
        "    return (shown - offset).replace(tzinfo=timezone.utc)\n",
        "    return shown.replace(tzinfo=ZoneInfo(zone)).astimezone(timezone.utc)\n"))


def check(root):
    same(read(root, "tests/test_back_to_back.py"), TEST.lstrip("\n"), "the visible test")
    done = run(["python3", "-B", "-m", "unittest"], root)
    need(done.returncode == 0, "the visible tests fail")
    cases(probe(root, HIDDEN), WANTED)


if __name__ == "__main__":
    main(globals())
