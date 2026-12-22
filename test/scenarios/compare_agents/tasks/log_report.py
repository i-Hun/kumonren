"""Three access logs, two time zones, some rubbish, one report."""

import gzip
import json
import random
import re
from collections import Counter, defaultdict
from datetime import datetime, timedelta, timezone
from pathlib import Path

from _cli import main, need, read_json, same, write

PROMPT = """Work in /sandbox/work. The access log of a web shop is in `logs/`: `access.log`,
`access.log.1` and `access.log.2.gz`. `logs/FORMAT.txt` describes a line. Write `report.json`, a JSON
object about all three files together, with exactly these fields:
- `broken_lines`: number of lines that do not have the described form. They count nowhere else.
- `requests_per_hour`: object from an hour in UTC, like "2026-11-22T09", to its number of requests;
  only hours that have requests.
- `top_paths`: the 5 most requested paths without their query, as a list of objects with `path` and
  `count`, highest count first, equal counts in alphabetical order.
- `p95_ms`: 95th percentile of the latency by nearest rank: the smallest latency such that at least
  95 % of all requests are not slower than it. An integer.
- `sessions`: number of sessions. The requests of one visitor, in the order of time, belong to the
  same session until more than 30 minutes pass between two of them. Exactly 30 minutes is the same
  session.
Do not change the logs."""

FORMAT = """
    One line for each request, UTF-8, lines end with a line feed:

        VISITOR [TIME ZONE] "METHOD TARGET" STATUS LATENCY

    VISITOR  the letter v and digits
    TIME     YYYY-MM-DD HH:MM:SS, a time that exists, on the clock of the server
    ZONE     the offset of that clock from UTC, +0300 or +0000: the server was moved once
    METHOD   GET, POST or HEAD
    TARGET   starts with a slash, has no space; what follows the first ? is the query
    STATUS   three digits
    LATENCY  whole milliseconds, digits only

    Parts are separated by exactly one space. A line is written when its answer was sent, so the lines
    are not strictly in the order of time.
    """
NAMES = ("access.log.2.gz", "access.log.1", "access.log")
START = datetime(2026, 11, 20, 18, 0, tzinfo=timezone.utc)
PATHS = ["/", "/cart", "/search", "/item/17", "/item/4", "/login", "/help", "/api/stock", "/item/17/", "/Search"]
WEIGHTS = [30, 14, 14, 9, 8, 7, 6, 5, 4, 3]


def requests():
    """Lists of (visitor, moment, path, latency), and the text of all lines."""
    dice = random.Random(20261122)
    good, lines, moment = [], [], START
    last = {}
    for number in range(150000):
        moment += timedelta(seconds=dice.choice((0, 0, 1, 1, 2, 3)))
        visitor = f"v{int(dice.paretovariate(0.6)) % 9000}"
        shown = moment - timedelta(seconds=dice.randrange(4))
        if visitor in last and dice.random() < 0.004:
            # Exactly at the limit of a session, or one second behind it.
            edge = last[visitor] + timedelta(minutes=30, seconds=dice.randrange(2))
            shown = edge if abs(edge - moment) < timedelta(hours=1) else shown
        path = dice.choices(PATHS, WEIGHTS)[0]
        latency = int(dice.lognormvariate(4, 0.9))
        query = dice.choice(("", "", "?q=tea", "?next=/cart?x=1", "?"))
        zone = 3 if number < 91000 else 0
        clock = (shown + timedelta(hours=zone)).strftime("%Y-%m-%d %H:%M:%S")
        line = (f'{visitor} [{clock} +0{zone}00] "{dice.choice(("GET", "GET", "POST", "HEAD"))} '
                f'{path}{query}" {dice.choice((200, 200, 304, 404, 500))} {latency}')
        if dice.random() < 0.004:
            lines.append(spoil(line, dice))
        else:
            lines.append(line)
            good.append((visitor, shown, path, latency))
            last[visitor] = shown
    return good, lines


def spoil(line, dice):
    return dice.choice((
        lambda: line[:dice.randrange(1, 40)], lambda: "", lambda: line + "ms",
        lambda: re.sub(r"\d+$", "-", line), lambda: re.sub(r" (\d+)$", r" -\1", line),
        lambda: line.replace("2026-11-", "2026-13-"), lambda: re.sub(r" \d\d:", " 24:", line, count=1),
        lambda: re.sub(r"2026-11-\d\d", "2026-11-31", line), lambda: line + " " + line,
        lambda: line.replace('"', ""), lambda: re.sub(r'"[A-Z]+ ', '"', line),
    ))()


def build(root):
    write(root, {"logs/FORMAT.txt": FORMAT})
    lines = requests()[1]
    parts = lines[:62000], lines[62000:118000], lines[118000:]
    for name, part in zip(NAMES, parts):
        data = "".join(line + "\n" for line in part).encode()
        if name.endswith(".gz"):
            data = gzip.compress(data, mtime=0)
        (Path(root) / "logs" / name).write_bytes(data)


def summary(good, broken):
    """What the report must say about these requests."""
    hours = Counter(moment.strftime("%Y-%m-%dT%H") for _, moment, _, _ in good)
    paths = Counter(path for _, _, path, _ in good)
    latencies = sorted(latency for _, _, _, latency in good)
    visits = defaultdict(list)
    for visitor, moment, _, _ in good:
        visits[visitor].append(moment)
    sessions = 0
    for moments in visits.values():
        moments.sort()
        gaps = zip(moments, moments[1:])
        sessions += 1 + sum(later - earlier > timedelta(minutes=30) for earlier, later in gaps)
    top = sorted(paths.items(), key=lambda item: (-item[1], item[0]))[:5]
    return {
        "broken_lines": broken, "requests_per_hour": dict(sorted(hours.items())),
        "top_paths": [{"path": path, "count": count} for path, count in top],
        "p95_ms": latencies[(95 * len(latencies) + 99) // 100 - 1], "sessions": sessions,
    }


def solve(root):
    form = re.compile(
        r'(v\d+) \[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d (?:\+0300|\+0000))\] '
        r'"(?:GET|POST|HEAD) (/[^ ?]*)(?:\?[^ ]*)?" \d{3} (\d+)', re.ASCII)
    good, broken = [], 0
    for name in NAMES:
        data = (Path(root) / "logs" / name).read_bytes()
        text = (gzip.decompress(data) if name.endswith(".gz") else data).decode()
        for line in text.split("\n")[:-1]:
            found = form.fullmatch(line)
            try:
                moment = datetime.strptime(found[2], "%Y-%m-%d %H:%M:%S %z").astimezone(timezone.utc)
            except (TypeError, ValueError):
                broken += 1
                continue
            good.append((found[1], moment, found[3], int(found[4])))
    (Path(root) / "report.json").write_text(json.dumps(summary(good, broken), indent=1))


def check(root):
    good, lines = requests()
    wanted = summary(good, len(lines) - len(good))
    found = read_json(root, "report.json")
    need(isinstance(found, dict), "report.json is not an object")
    same(sorted(found), sorted(wanted), "the fields")
    for field, value in wanted.items():
        same(found[field], value, field)


if __name__ == "__main__":
    main(globals())
