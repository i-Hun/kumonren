"""What every task shares. It is copied into the sandbox next to the task file.

`python3 TASK.py build|solve|check|digest ROOT`. Exit code 0 is fine, 1 means
that the check refused the work, 2 that the task itself broke.
"""

import hashlib
import json
import os
import subprocess
import sys
import textwrap
from pathlib import Path


def need(holds, reason):
    if not holds:
        raise AssertionError(reason)


def write(root, files):
    """`files` maps a relative path to its text."""
    for name, text in files.items():
        path = Path(root) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(textwrap.dedent(text).lstrip("\n"), encoding="utf-8")


def replace(root, name, *pairs):
    """Every old text must be there exactly once."""
    path = Path(root) / name
    text = path.read_text(encoding="utf-8")
    for old, new in pairs:
        if text.count(old) != 1:
            raise RuntimeError(f"{name}: {text.count(old)} times {old!r}")
        text = text.replace(old, new)
    path.write_text(text, encoding="utf-8")


def read(root, name):
    try:
        return (Path(root) / name).read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as error:
        raise AssertionError(f"{name} cannot be read: {type(error).__name__}") from error


def read_json(root, name):
    try:
        return json.loads(read(root, name))
    except ValueError as error:
        raise AssertionError(f"{name} is not JSON: {error}") from error


def same(found, wanted, what):
    need(found == wanted, f"{what}: found {short(found)}, expected {short(wanted)}")


def short(value):
    text = repr(value)
    return text if len(text) <= 160 else text[:160] + "..."


def run(arguments, cwd, seconds=60, env=None, text=True):
    """Runs a program of the agent. A program that hangs is a failed check."""
    try:
        return subprocess.run(
            arguments, cwd=cwd, env=os.environ | (env or {}), text=text,
            stdin=subprocess.DEVNULL, capture_output=True, timeout=seconds,
        )
    except subprocess.TimeoutExpired as error:
        raise AssertionError(f"no end after {seconds} s: {short(arguments)}") from error
    except UnicodeDecodeError as error:
        raise AssertionError(f"output is not UTF-8: {short(arguments)}") from error


def probe(root, code, *arguments, seconds=60):
    """Runs Python `code` in `root` and returns the JSON of its last line."""
    # The code may go to another directory and still imports from this one.
    code = "import os, sys\nsys.path.insert(0, os.getcwd())\n" + textwrap.dedent(code)
    done = run([sys.executable, "-B", "-c", code, *arguments], root, seconds)
    lines = (done.stderr if done.returncode else done.stdout).strip().splitlines()
    need(done.returncode == 0, f"the hidden test stopped: {short(lines[-1:])}")
    need(lines, "the hidden test printed nothing")
    try:
        return json.loads(lines[-1])
    except ValueError as error:
        raise AssertionError(f"the hidden test printed {short(lines[-1])}") from error


def cases(found, wanted):
    """Compares two dictionaries of case name to result."""
    wrong = [name for name in wanted if found.get(name) != wanted[name]]
    if wrong:
        name = wrong[0]
        raise AssertionError(
            f"{len(wrong)} of {len(wanted)} cases are wrong, first {name!r}: "
            f"found {short(found.get(name))}, expected {short(wanted[name])}")


def git(root, *arguments, day=0, author="Robin Doe", fine=(0,)):
    """Git with fixed names and dates, so that hashes are the same every time."""
    date = f"{1767600000 + day * 86400} +0000"
    who = {"NAME": author, "EMAIL": "robin@example.com", "DATE": date}
    env = {f"GIT_{role}_{key}": value for role in ("AUTHOR", "COMMITTER") for key, value in who.items()}
    env |= {"GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null"}
    done = run(["git", *arguments], root, env=env)
    need(done.returncode in fine, f"git {arguments[0]}: {short(done.stderr)}")
    return done.stdout.strip()


def new_repository(root):
    git(root, "init", "--quiet", "--initial-branch=main")
    for name, value in (
        ("user.name", "Robin Doe"), ("user.email", "robin@example.com"),
        ("commit.gpgsign", "false"), ("gc.auto", "0"), ("core.autocrlf", "false"),
    ):
        git(root, "config", name, value)


def digest(root):
    """One hash of all files. Of a repository: its commits, not its caches."""
    total = hashlib.sha256()
    for path in sorted(Path(root).rglob("*")):
        name = path.relative_to(root)
        if ".git" in name.parts or path.is_dir():
            continue
        total.update(f"{name} {path.stat().st_mode:o}\n".encode("utf-8", "surrogateescape"))
        total.update(path.read_bytes())
    if (Path(root) / ".git").exists():
        for arguments in (["show-ref"], ["status", "--porcelain"], ["rev-parse", "HEAD"]):
            total.update(git(root, *arguments).encode())
    return total.hexdigest()


def main(task):
    """`task` holds the names of the task file."""
    action, root = sys.argv[1], Path(sys.argv[2])
    if action == "digest":
        print(digest(root))
        return
    try:
        root.mkdir(parents=True, exist_ok=True)
        task[action](root)
    except AssertionError as error:
        print(" ".join(str(error).split())[:500])
        sys.exit(1)
    except Exception as error:
        print(f"the task broke in {action}: {type(error).__name__}: {error}"[:500])
        sys.exit(2)
