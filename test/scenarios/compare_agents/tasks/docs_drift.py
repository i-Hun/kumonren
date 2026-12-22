"""A manual that no longer describes the options of its program."""

import json
from pathlib import Path

from _cli import main, need, probe, read, read_json, same, write

PROMPT = """Work in /sandbox/work. `harvest.py` is a command line program, `manual.txt` describes its
options. Over time they drifted apart. The program is right. Compare them and write `drift.json`: one
object with exactly these four lists, each sorted by `option`:
- `undocumented`: options of the program that the manual does not describe, as strings;
- `removed`: options that the manual describes and the program does not have, as strings;
- `wrong_type`: options in both whose type differs, as objects {"option", "manual", "code"};
- `wrong_default`: options in both whose default differs, as objects {"option", "manual", "code"}.
An option is named by its first long name, with the two minus signs. `--help` does not count; options
that the help of the program hides do. The types are the words of the manual: `integer`, `number`
(with a fraction), `text`, `choice`, `list` (may be given several times) and `flag` (no value).
Defaults are the texts of the manual: `none` when there is none, `off` or `on` for a flag, `empty` for
an empty list, otherwise the value as Python prints it with str(). The default is the value that the
program really uses when the option is not given and no environment variable is set. An option whose
type differs is not in `wrong_default`. Do not change the program or the manual."""

PROGRAM = '''
    """Collects pages of a site. See manual.txt."""

    import argparse
    import json
    import os

    import limits

    STAGES = ("fetch", "parse", "store")
    TABLE = [
        # name, short name, type, default, help
        ("--user-agent", "-A", str, "harvest/2", "how the program calls itself"),
        ("--delay", "-d", float, 0.5, "seconds between two pages"),
        ("--depth", None, int, limits.DEPTH, "how many links away from the start"),
        ("--proxy", None, str, None, "address of a proxy"),
        ("--max-bytes", None, int, limits.MEGABYTE * 8, "largest page"),
        ("--state-dir", None, str, "state", "where a stopped run is remembered"),
    ]


    def parser():
        made = argparse.ArgumentParser(prog="harvest")
        made.add_argument("start", nargs="?", default="http://localhost/")
        made.add_argument("--output", "-o", default="pages.jsonl", help="file for the result")
        made.add_argument("--format", choices=["jsonl", "csv", "sqlite"], default="jsonl")
        made.add_argument("--quiet", "-q", action="store_true", help="print nothing")
        made.add_argument("--no-robots", action="store_true", help="ignore robots.txt")
        made.add_argument("--exclude", action="append", default=[], help="pattern of addresses to skip")
        made.add_argument("--header", "-H", action="append", default=[], help="one more header")
        made.add_argument("--colour", "--color", choices=["auto", "always", "never"], default="auto")
        made.add_argument("--trace-sql", action="store_true", help=argparse.SUPPRESS)
        made.add_argument("--seed", type=int, help="for the order of pages")
        for name, short, kind, default, text in TABLE:
            names = [name] + ([short] if short else [])
            made.add_argument(*names, type=kind, default=default, help=text)
        for number, stage in enumerate(STAGES):
            made.add_argument(f"--{stage}-workers", type=int, default=2 ** (3 - number))
            if stage != "parse":
                made.add_argument(f"--{stage}-timeout", type=float, default=10 * (number + 1))
        for group in limits.RETRIES:
            made.add_argument(f"--retry-{group}", type=int, default=limits.RETRIES[group])
        cache = made.add_mutually_exclusive_group()
        cache.add_argument("--cache", dest="cache", action="store_true", default=True)
        cache.add_argument("--refresh", action="store_true", help="read the pages again")
        made.set_defaults(delay=float(os.environ.get("HARVEST_DELAY", limits.DELAY)), quiet=False)
        return made


    if __name__ == "__main__":
        print(json.dumps(vars(parser().parse_args()), indent=1))
    '''
LIMITS = '''
    """Numbers that more than one module needs."""

    MEGABYTE = 1024 * 1024
    DEPTH = 6
    DELAY = "0.25"
    RETRIES = {"http": 3, "dns": 1}
    RETRIES["disk"] = RETRIES["http"] * 2
    '''
# Option, other name, type and default in the manual, text. None: not in the program.
MANUAL = [
    ("--output", "-o", "text", "pages.jsonl", "File for the result."),
    ("--format", None, "choice", "jsonl", "One of jsonl, csv and sqlite."),
    ("--quiet", "-q", "flag", "off", "Print nothing. Older versions had --silent for this."),
    ("--no-robots", None, "flag", "off", "Ignore robots.txt."),
    ("--exclude", None, "text", "none", "Pattern of addresses to skip."),
    ("--header", "-H", "list", "empty", "One more header for each request."),
    ("--colour", "--color", "flag", "on", "Use colours."),
    ("--seed", None, "integer", "0", "For the order of pages."),
    ("--user-agent", "-A", "text", "harvest/1", "How the program calls itself."),
    ("--delay", "-d", "number", "0.5", "Seconds between two pages, see also --burst."),
    ("--depth", None, "integer", "6", "How many links away from the start."),
    ("--proxy", None, "text", "none", "Address of a proxy."),
    ("--max-bytes", None, "integer", "8000000", "Largest page."),
    ("--burst", None, "integer", "5", "Pages that may come without a delay."),
    ("--fetch-workers", None, "integer", "8", "Threads that read pages."),
    ("--parse-workers", None, "integer", "8", "Threads that take pages apart."),
    ("--store-workers", None, "integer", "2", "Threads that write."),
    ("--fetch-timeout", None, "integer", "10", "Seconds for one page."),
    ("--parse-timeout", None, "number", "20", "Seconds for the work on one page."),
    ("--store-timeout", None, "number", "30", "Seconds for one write."),
    ("--retry-http", None, "integer", "3", "New attempts after an error of the server."),
    ("--retry-disk", None, "integer", "3", "New attempts after an error of the disk."),
    ("--cache", None, "flag", "off", "Take known pages from the disk."),
    ("--login", None, "text", "none", "Name for the site."),
]


def manual():
    lines = [
        "harvest - collects the pages of a site", "", "Usage: harvest [OPTIONS] [START]", "",
        "Type and default of an option are in brackets. --help prints a short overview.", "", "OPTIONS", ""]
    for name, other, kind, default, text in MANUAL:
        lines += [f"  {name}{', ' + other if other else ''}  [{kind}, default: {default}]", f"      {text}", ""]
    lines += ["EXAMPLES", "", "  harvest --depth 2 --state-dir /tmp/x http://localhost/", "",
              "The options --retry-dns and --refresh are planned."]
    return "\n".join(lines) + "\n"


def pairs(**wrong):
    return [{"option": f"--{name.replace('_', '-')}", "manual": left, "code": right}
            for name, (left, right) in sorted(wrong.items())]


# Written by hand from the program above, and compared with it in `check`.
DRIFT = {
    "undocumented": ["--refresh", "--retry-dns", "--state-dir", "--trace-sql"],
    "removed": ["--burst", "--login", "--parse-timeout"],
    "wrong_type": pairs(exclude=("text", "list"), colour=("flag", "choice"), fetch_timeout=("integer", "number")),
    "wrong_default": pairs(
        cache=("off", "on"), delay=("0.5", "0.25"), max_bytes=("8000000", "8388608"), parse_workers=("8", "4"),
        retry_disk=("3", "6"), seed=("0", "none"), user_agent=("harvest/1", "harvest/2")),
}

INSPECT = '''
import json, os
os.environ.pop("HARVEST_DELAY", None)
import harvest
made, found = harvest.parser(), {}
used = vars(made.parse_args([]))
for action in made._actions:
    names = [name for name in action.option_strings if name.startswith("--")]
    if not names or names[0] == "--help":
        continue
    value = used[action.dest]
    kind = (
        "flag" if action.nargs == 0 else "list" if isinstance(value, list) else "choice" if action.choices
        else {int: "integer", float: "number"}.get(action.type, "text"))
    text = "none" if value is None else "empty" if value == [] else str(value)
    found[names[0]] = [kind, {"True": "on", "False": "off"}.get(text, text)]
print(json.dumps(found))
'''


def compare(root):
    """The drift, found by asking the program itself."""
    code = probe(root, INSPECT)
    known = {name: (kind, default) for name, _, kind, default, _ in MANUAL}
    both = sorted(known.keys() & code.keys())
    lists = {"undocumented": sorted(code.keys() - known.keys()), "removed": sorted(known.keys() - code.keys())}
    types = [name for name in both if known[name][0] != code[name][0]]
    others = [name for name in both if name not in types and known[name][1] != code[name][1]]
    for field, index, names in (("wrong_type", 0, types), ("wrong_default", 1, others)):
        lists[field] = [{"option": n, "manual": known[n][index], "code": code[n][index]} for n in names]
    return lists


def build(root):
    write(root, {"harvest.py": PROGRAM, "limits.py": LIMITS, "manual.txt": manual()})


def solve(root):
    (Path(root) / "drift.json").write_text(json.dumps(compare(root), indent=1))


def check(root):
    same(read(root, "manual.txt"), manual(), "manual.txt")
    same(compare(root), DRIFT, "the drift of the program in this directory")
    found = read_json(root, "drift.json")
    need(isinstance(found, dict), "drift.json is not an object")
    same(sorted(found), sorted(DRIFT), "the fields")
    for field, wanted in DRIFT.items():
        same(found[field], wanted, field)


if __name__ == "__main__":
    main(globals())
