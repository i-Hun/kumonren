"""One of sixty commits made a function wrong. Find it, repair it on top."""

import json
import tempfile
from pathlib import Path

from _cli import main, cases, git, need, new_repository, probe, read, same, write

PROMPT = """Work in /sandbox/work, a git repository with the Python package `textkit`. In the past
`parse_duration("1.5h")` in `textkit/duration.py` returned 5400, now it returns 3600. One commit of
the branch `main` made it wrong.
- Write the full hash of that commit to `answer.txt` in the root of the repository.
- Repair `parse_duration` so that it again does what its docstring says for every fraction, and keep
  everything that later commits added.
- Commit the repair on top of `main`. Do not rewrite the existing commits. No other file that git
  knows may be left with uncommitted changes; `answer.txt` itself may be committed or not."""

GUILTY = 34
HEAD = '''
"""Durations as people write them."""

import re

{tables}

def parse_duration(text):
    """Whole seconds of a text like "1h 30m"; what is left of a second is cut off.

    A number may have a fraction: "1.5h" is 5400.{more}
    Raises ValueError for any other text.
    """
{body}
'''
LOOP = '''
{sign}    parts = re.findall(r"{pattern}", text)
    if not parts or "".join(number + unit for number, unit in parts) != text.replace(" ", ""):
        raise ValueError(f"not a duration: {{text!r}}")
    return {result}
'''
FORMAT = '''

def format_duration(seconds):
    """The shortest text that parse_duration turns into `seconds`."""
    parts = []
    for unit, size in (("d", 86400), ("h", 3600), ("m", 60), ("s", 1)):
        count, seconds = divmod(seconds, size)
        if count:
            parts.append(f"{count}{unit}")
    return " ".join(parts) or "0s"
'''
TOPICS = ("slug", "wrap", "indent", "title", "strip_tags", "initials", "count_words", "reverse_lines", "squeeze")
BODIES = (
    'return "-".join(text.lower().split())', 'return "\\n".join(text.split(". "))',
    'return "\\n".join("  " + line for line in text.splitlines())', "return text.title()",
    'return text.replace("<", "").replace(">", "")', 'return "".join(word[0] for word in text.split())',
    "return len(text.split())", 'return "\\n".join(reversed(text.splitlines()))', 'return " ".join(text.split())',
)


def duration(number):
    """The module after commit `number`."""
    units = {"h": 3600, "m": 60, "s": 1}
    if number >= 12:
        units["d"] = 86400
    more = ""
    if number >= 41:
        units["w"] = 604800
        more += '\n    Weeks are "w".'
    sign, factor = "", ""
    if number >= 47:
        more += '\n    A minus in front of the text makes all of it negative: "-1h 30m" is -5400.'
        sign = '    sign = -1 if text.startswith("-") else 1\n    text = text.removeprefix("-")\n'
        factor = "sign * "
    if number >= 53:
        more += '\n    The case of the units has no meaning.'
        sign += "    text = text.lower()\n"
    letters = "".join(units)
    pattern = rf"(\d+(?:\.\d+)?)\s*([{letters}])"
    if number < 21:
        tables, value = "", f"float(number) * {{{', '.join(f'{k!r}: {v}' for k, v in units.items())}}}[unit]"
        value = value.replace("'", '"')
    else:
        table = ", ".join(f'"{unit}": {size}' for unit, size in units.items())
        tables, value = f"UNITS = {{{table}}}\n", "float(number) * UNITS[unit]"
    result = f"{factor}int(sum({value} for number, unit in parts))"
    if number >= GUILTY:
        # The guilty commit gives every part its own whole number of seconds.
        tables += "\n\ndef _seconds(number, unit):\n    return int(float(number)) * UNITS[unit]\n"
        result = f"{factor}sum(_seconds(number, unit) for number, unit in parts)"
    body = LOOP.format(sign=sign, pattern=pattern, result=result).strip("\n")
    text = HEAD.format(tables=tables, more=more, body=body).lstrip("\n")
    return text + (FORMAT if number >= 27 else "")


MESSAGES = {
    1: "Parse durations", 12: "Parse days", 21: "Name the table of units", 27: "Format durations",
    GUILTY: "Move the arithmetic of a part into its own function", 41: "Parse weeks",
    47: "Parse negative durations", 53: "Ignore the case of units",
}


def build(root):
    new_repository(root)
    write(root, {"textkit/__init__.py": '"""Small helpers for text."""\n', "CHANGES.log": "Changes\n"})
    git(root, "add", ".")
    git(root, "commit", "-qm", "Start")
    known = ""
    for number in range(1, 61):
        message = MESSAGES.get(number)
        path = Path(root) / "textkit/duration.py"
        path.write_text(duration(number))
        if not message:
            topic = TOPICS[number % 9]
            if topic not in known:
                known += topic + " "
                text = f'"""{topic}"""\n\n\ndef {topic}(text):\n    {BODIES[number % 9]}\n'
                message = f"Add {topic}"
            else:
                text = read(root, f"textkit/{topic}.py") + f"\n\n{topic.upper()}_{number} = {topic}\n"
                message = f"Another name for {topic}"
            write(root, {f"textkit/{topic}.py": text})
        # For three commits nobody could import the package: they are neither good nor bad.
        extra = "from textkit.missing import nothing\n" if 30 <= number <= 32 else ""
        write(root, {"textkit/__init__.py": '"""Small helpers for text."""\n' + extra})
        with open(Path(root) / "CHANGES.log", "a") as file:
            file.write(f"{number}. {message}\n")
        git(root, "add", ".", day=number)
        git(root, "commit", "-qm", message, day=number, author=("Robin Doe", "Kim Roe")[number % 2])


HIDDEN = '''
import json, sys
from textkit.duration import format_duration, parse_duration

def call(text):
    try:
        return parse_duration(text)
    except ValueError:
        return "ValueError"

print(json.dumps({text: call(text) for text in json.loads(sys.argv[1])}
    | {"formats": [format_duration(90061), format_duration(0)]}))
'''
WANTED = {
    "1.5h": 5400, "0.25d": 21600, "1.5h 0.5m": 5430, "0.5w": 302400, "-1.5h": -5400, "-1h 30m": -5400,
    "2.75m": 165, "1.5s": 1, "0.5s 0.5s": 1, "0.75s 1.75s": 2, "-1.5s": -1, "0.5D 1.5H": 48600,
    "3 h": 10800, "1w 2d 3h 4m 5s": 788645, "90s": 90, "0s": 0, "": "ValueError", "5": "ValueError",
    "1.h": "ValueError", "1h x": "ValueError", "h": "ValueError", "--1h": "ValueError", "2y": "ValueError",
}


def original(root):
    """Hashes of the built commits, oldest first, by building them again."""
    with tempfile.TemporaryDirectory() as other:
        build(Path(other))
        return git(other, "rev-list", "--reverse", "HEAD").split()


def solve(root):
    guilty = git(root, "log", "--format=%H", "--grep=arithmetic of a part")
    write(root, {"answer.txt": guilty + "\n"})
    path = Path(root) / "textkit/duration.py"
    text = path.read_text()
    text = text.replace("return int(float(number)) *", "return float(number) *")
    text = text.replace("sum(_seconds(number, unit) for number, unit in parts)",
                        "int(sum(_seconds(number, unit) for number, unit in parts))")
    path.write_text(text)
    git(root, "commit", "-qam", "Count fractions again", day=70)


def check(root):
    commits = original(root)
    need((Path(root) / ".git").is_dir(), "the repository is gone")
    same(read(root, "answer.txt").strip(), commits[GUILTY], "the hash in answer.txt")
    history = git(root, "rev-list", "--first-parent", "--reverse", "main").split()
    same(history[:len(commits)], commits, "the old commits of main")
    need(len(history) > len(commits), "main has no new commit")
    dirty = [line for line in git(root, "status", "--porcelain", "--untracked-files=no").splitlines()
             if not line.endswith("answer.txt")]
    same(dirty, [], "uncommitted changes")
    same(git(root, "diff", "--name-only", "HEAD", "main"), "", "difference between HEAD and main")
    names = [name for name in WANTED if name != "formats"]
    cases(probe(root, HIDDEN, json.dumps(names)), WANTED | {"formats": ["1d 1h 1m 1s", "0s"]})
    kept = git(root, "ls-tree", "-r", "--name-only", "main").splitlines()
    before = git(root, "ls-tree", "-r", "--name-only", commits[-1]).splitlines()
    same(sorted(set(before) - set(kept)), [], "files that disappeared")


if __name__ == "__main__":
    main(globals())
