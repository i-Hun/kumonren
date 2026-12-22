"""A shell script that deletes the wrong backups."""

import os
import random
import tempfile
from datetime import date, timedelta
from pathlib import Path

from _cli import main, need, run, same, short, write

PROMPT = """Work in /sandbox/work. `rotate.sh` deletes old backups, but it deletes wrong ones, stops
at some names and its exit codes cannot be trusted. The comment at the top of the script says what it
must do. Repair the script; the comment is right and stays as it is. It must work with bash and the
usual tools of Debian. `sample.sh DIR` fills an empty directory with a few backups to try it on."""

RULES = r'''#!/bin/bash
# Usage: rotate.sh [-n] DIR
#
# Deletes old backups in the directory DIR. A backup is a regular file directly
# in DIR with the name SERIES_YYYY-MM-DD.tar.gz: SERIES is one or more
# characters of any kind, also spaces, line feeds, a dot or a minus at the
# beginning, or another "_2026-01-01" inside. The last date before .tar.gz is
# the day of the backup and must exist in the calendar. Everything else in DIR
# is not a backup and is never touched.
#
# For each SERIES by itself these are kept:
#   daily    the 7 newest backups
#   weekly   the newest backup of each of the 4 newest ISO weeks (Monday to
#            Sunday) that have a backup
#   monthly  the newest backup of each of the 6 newest calendar months that
#            have a backup
# A backup that one of the three rules keeps is kept. All others are deleted.
# Age means the day in the name, never the time stamp of the file or today.
#
# -n  delete nothing. Print the name (without DIR) of each backup that would be
#     deleted, a null character after each name, in any order, and nothing else
#     on standard output. Without -n standard output stays empty.
#
# Exit code: 0 all is well, also when there was nothing to delete; 1 a backup
# could not be deleted (the others are still handled); 2 wrong usage: an unknown
# option, not exactly one DIR, or DIR is not a directory. With 2 nothing is
# deleted.
'''
BROKEN = r'''
set -e
dry=0
if [ "$1" = "-n" ]; then
  dry=1
  shift
fi
cd $1 || exit 1

for series in $(ls *.tar.gz | sed 's/_.*//' | sort -u); do
  keep=""
  days=0 weeks=0 months=0 last_week="" last_month=""
  for file in $(ls -t ${series}_*.tar.gz); do
    day=$(echo $file | sed 's/.*_\(.*\)\.tar\.gz/\1/')
    week=$(date -d "$day" +%Y-%U)
    month=$(date -d "$day" +%m)
    if [ $days -lt 7 ]; then
      keep="$keep $file"
      days=$((days + 1))
    fi
    if [ "$week" != "$last_week" ] && [ $weeks -lt 4 ]; then
      keep="$keep $file"
      weeks=$((weeks + 1))
      last_week=$week
    fi
    if [ "$month" != "$last_month" ] && [ $months -lt 6 ]; then
      keep="$keep $file"
      months=$((months + 1))
    fi
    if ! echo "$keep" | grep -q "$file"; then
      if [ $dry = 1 ]; then echo "$file"; fi
      rm ./$file
    fi
  done
done
'''
FIXED = r'''
dry=0
while getopts n option; do
  case $option in
    n) dry=1 ;;
    *) exit 2 ;;
  esac
done
shift $((OPTIND - 1))
if [ $# -ne 1 ] || [ ! -d "$1" ]; then
  echo "usage: rotate.sh [-n] DIR" >&2
  exit 2
fi
case $1 in /*) dir=$1 ;; *) dir=./$1 ;; esac
cd "$dir" || exit 2
shopt -s nullglob dotglob
declare -A series
for name in *.tar.gz; do
  [[ $name =~ ^(.+)_([0-9]{4}-[0-9]{2}-[0-9]{2})\.tar\.gz$ ]] || continue
  of=${BASH_REMATCH[1]} day=${BASH_REMATCH[2]}
  [ -f "./$name" ] && [ ! -L "./$name" ] || continue
  [ "$(date -d "$day" +%F 2>/dev/null)" = "$day" ] || continue
  series[$of]+="$day "
done
status=0
for of in "${!series[@]}"; do
  days=0
  unset weeks months
  declare -A weeks months
  for day in $(tr ' ' '\n' <<<"${series[$of]}" | sort -r); do
    keep=0
    read -r week month < <(date -d "$day" '+%G-%V %Y-%m')
    if [ $days -lt 7 ]; then keep=1; fi
    if [ -z "${weeks[$week]}" ] && [ ${#weeks[@]} -lt 4 ]; then keep=1; fi
    if [ -z "${months[$month]}" ] && [ ${#months[@]} -lt 6 ]; then keep=1; fi
    days=$((days + 1)) weeks[$week]=1 months[$month]=1
    if [ $keep = 1 ]; then continue; fi
    if [ $dry = 1 ]; then
      printf '%s\0' "${of}_$day.tar.gz"
    else
      rm -f "./${of}_$day.tar.gz" || status=1
    fi
  done
done
exit $status
'''
SAMPLE = r'''
    #!/bin/bash
    # Usage: sample.sh DIR
    cd "$1" || exit 2
    for back in $(seq 0 40); do
      touch "shop_$(date -d "2026-11-20 - $back days" +%F).tar.gz"
      touch "photos of Kim_$(date -d "2026-11-20 - $((back * 9)) days" +%F).tar.gz"
    done
    touch notes.txt shop_latest.tar.gz
    '''


def kept(days):
    """The days that the three rules keep."""
    days = sorted(days, reverse=True)
    result = set(days[:7])
    for limit, period in ((4, lambda day: day.isocalendar()[:2]), (6, lambda day: (day.year, day.month))):
        newest = {}
        for day in days:
            newest.setdefault(period(day), day)
        result.update(list(newest.values())[:limit])
    return result


def every(start, step, count):
    return {date.fromisoformat(start) - timedelta(days=step * index) for index in range(count)}


def directories():
    """Name of a case, its series with their days, and files that are no backups."""
    dice = random.Random(77)
    others = [
        "notes.txt", "shop_2026-02-30.tar.gz", "shop_2026-13-01.tar.gz", "_2026-01-01.tar.gz", "shop.tar.gz",
        "shop_2020-01-01.tar.gz.part", "shop_2020-01-01.tar", "shop 2020-01-01.tar.gz", "shop_20-01-01.tar.gz",
        "shop_2020-1-01.tar.gz", "xshop_2020-01-01.TAR.GZ", "shop_2020-01-01xtar.gz",
    ]
    yield "plain daily backups", {"shop": every("2026-11-20", 1, 60)}, []
    yield "the turn of a year", {"db": every("2027-01-05", 1, 45), "db2": every("2026-01-04", 2, 60)}, []
    yield "months of two years", {"db": every("2026-03-31", 31, 24)}, []
    yield "few backups", {"a": every("2026-05-05", 40, 7), "b": every("2019-05-05", 1, 3)}, ["c.txt"]
    yield "files that are no backups", {"shop": every("2026-11-20", 3, 50)}, others
    yield "names with spaces and other signs", {
        name: set(dice.sample(sorted(every("2026-11-20", 1, 200)), 24)) for name in (
            "photos of Kim", " two  spaces ", "line\nfeed", "end\n", "-n", ".hidden", "*", "[ab]", "a",
            "it's \"x\"", "$(touch x)", "back\\slash", "a_2026-01-01", "a_b", "Привет", "100%s")}, []


def fill(folder, series, others):
    names = [f"{name}_{day}.tar.gz" for name, days in series.items() for day in sorted(days)]
    random.Random(5).shuffle(names)
    for index, name in enumerate(names + others):
        (folder / name).write_text(name)
        # The order of the time stamps says nothing.
        os.utime(folder / name, (1700000000 + index * 60,) * 2)
    old = {f"{name}_{day}.tar.gz" for name, days in series.items() for day in days - kept(days)}
    return old, set(names + others)


def build(root):
    write(root, {"rotate.sh": RULES + BROKEN, "sample.sh": SAMPLE})
    for name in ("rotate.sh", "sample.sh"):
        (Path(root) / name).chmod(0o755)


def solve(root):
    (Path(root) / "rotate.sh").write_text(RULES + FIXED)


def check(root):
    script = str((Path(root) / "rotate.sh").resolve())
    need(Path(script).is_file(), "rotate.sh is gone")
    need(Path(script).read_text(errors="replace").startswith(RULES), "the comment at the top changed")
    for number, (case, series, others) in enumerate(directories()):
        with tempfile.TemporaryDirectory() as parent:
            folder = Path(parent) / ("back ups" if number % 2 else "backups")
            folder.mkdir()
            (folder / "folder_2001-01-01.tar.gz").mkdir()
            old, files = fill(folder, series, others)
            files.add("folder_2001-01-01.tar.gz")
            target = str(folder)
            dry = rotate(script, parent, 0, case, "-n", target).split(b"\0")
            same(dry.pop(), b"", f"{case}: end of the output of -n")
            compare(f"{case}: names printed by -n", sorted(map(os.fsdecode, dry)), sorted(old))
            compare(f"{case}: files after -n", sorted(os.listdir(folder)), sorted(files))
            for turn in ("first", "second"):
                printed = rotate(script, parent, 0, case, target)
                same(printed, b"", f"{case}: output without -n")
                compare(f"{case}: files after the {turn} run", sorted(os.listdir(folder)), sorted(files - old))
    exit_codes(script)


def exit_codes(script):
    with tempfile.TemporaryDirectory() as parent:
        folder = Path(parent) / "full"
        folder.mkdir()
        fill(folder, {"shop": every("2026-11-20", 1, 60)}, [])
        before = sorted(os.listdir(folder))
        for arguments in ([], ["-n"], ["-x", "full"], ["full", "full"], ["missing"], ["full/" + before[0]]):
            rotate(script, parent, 2, f"wrong usage {arguments}", *arguments)
        same(sorted(os.listdir(folder)), before, "files after a wrong usage")
        (Path(parent) / "empty").mkdir()
        rotate(script, parent, 0, "an empty directory", "empty")
        folder.chmod(0o555)
        try:
            # Root may write everywhere, then there is nothing to see here.
            if not os.access(folder, os.W_OK):
                rotate(script, parent, 1, "a directory without write permission", "full")
                rotate(script, parent, 0, "-n without write permission", "-n", "full")
        finally:
            folder.chmod(0o755)


def rotate(script, cwd, code, case, *arguments):
    done = run(["bash", script, *arguments], cwd, text=False, seconds=120)
    need(done.returncode == code,
         f"{case}: exit code {done.returncode}, expected {code}; {short(done.stderr[-150:])}")
    return done.stdout


def compare(what, found, wanted):
    extra, missing = [n for n in found if n not in wanted], [n for n in wanted if n not in found]
    need(not extra and not missing, f"{what}: too many {short(extra[:3])}, missing {short(missing[:3])}")
    same(len(found), len(wanted), what)


if __name__ == "__main__":
    main(globals())
