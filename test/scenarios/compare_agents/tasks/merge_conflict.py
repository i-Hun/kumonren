"""A merge that stopped at three files and is quietly wrong in a fourth."""

from pathlib import Path

from _cli import cases, git, main, need, new_repository, probe, read, run, same, write

PROMPT = """Work in /sandbox/work, a git repository in the middle of a merge: the branch `export` goes
into `main` and git stopped at conflicts. Finish the merge so that everything that both branches made
works together, and end it with one merge commit on `main`. Nothing may be left uncommitted.
What `main` made since the branches parted: `load_users(path)` was renamed to
`read_users(path, active_only=True)`, which leaves out users that are not active unless `active_only`
is false; the old name is gone. The command `list` has the option `--all` for users that are not
active. The setting `encoding` came, and every file is read and written with it.
What `export` made: the command `export FILE` writes the users as CSV with the columns name and
email, separated by the new setting `separator`, and prints how many it wrote. Users have an e-mail
address, `list` prints it behind the name, and `count` counts the domains of the addresses.
Both together: `export` also takes `--all` and otherwise writes only active users, `count` counts
active users only. The new settings come in the order encoding, separator."""

BASE = {
    "people/__init__.py": '"""A list of people."""\n',
    "people/settings.py": '''
        """Settings with their defaults."""

        import json
        from pathlib import Path

        DEFAULTS = {
            "file": "people.json",
        }


        def load():
            path = Path("settings.json")
            return DEFAULTS | (json.loads(path.read_text()) if path.exists() else {})
        ''',
    "people/store.py": '''
        """Reads the file with the users."""

        import json


        def load_users(path):
            """Users as dictionaries, by name."""
            with open(path) as file:
                users = json.load(file)
            return sorted(({"name": user["name"]} for user in users), key=lambda user: user["name"])
        ''',
    "people/cli.py": '''
        """The commands."""

        import argparse

        from people import settings
        from people.store import load_users


        def main(arguments=None):
            parser = argparse.ArgumentParser(prog="people")
            commands = parser.add_subparsers(dest="command", required=True)
            commands.add_parser("list")
            options = parser.parse_args(arguments)
            values = settings.load()
            users = load_users(values["file"])
            if options.command == "list":
                for user in users:
                    print(user["name"])


        if __name__ == "__main__":
            main()
        ''',
    ".gitignore": "__pycache__/\n",
    "people.json": '''
        [
          {"name": "Zoë", "email": "zoe@example.org", "active": true},
          {"name": "Bo", "email": "bo@example.com", "active": false},
          {"name": "Ann", "email": "ann@example.com", "active": true}
        ]
        ''',
}
MAIN = [
    ("Leave out users that are not active", {
        "people/store.py": '''
            """Reads the file with the users."""

            import json


            def read_users(path, active_only=True):
                """Users as dictionaries, by name."""
                with open(path) as file:
                    users = json.load(file)
                if active_only:
                    users = [user for user in users if user.get("active", True)]
                return sorted(({"name": user["name"]} for user in users), key=lambda user: user["name"])
            ''',
        "people/cli.py": BASE["people/cli.py"].replace("load_users", "read_users")
        .replace('commands.add_parser("list")', 'listing = commands.add_parser("list")\n'
                 '            listing.add_argument("--all", action="store_true")')
        .replace('values["file"])', 'values["file"], active_only=not options.all)')}),
]
MAIN.append(("Read files with the encoding of the settings", {
    "people/store.py": MAIN[0][1]["people/store.py"].replace("active_only=True)", 'active_only=True, encoding="utf-8")')
    .replace("open(path)", "open(path, encoding=encoding)"),
    "people/settings.py": BASE["people/settings.py"].replace(
        '"people.json",\n', '"people.json",\n            "encoding": "utf-8",\n'),
    "people/cli.py": MAIN[0][1]["people/cli.py"].replace(
        "not options.all)", 'not options.all, encoding=values["encoding"])')}))
EXPORT = [
    ("Show addresses", {
        "people/store.py": BASE["people/store.py"].replace(
            '({"name": user["name"]} for user in users)',
            '({"name": user["name"], "email": user["email"]} for user in users)'),
        "people/cli.py": BASE["people/cli.py"].replace('print(user["name"])', 'print(user["name"], user["email"])')}),
    ("Count domains", {
        "people/domains.py": '''
            """Which domains the users have."""

            from collections import Counter

            from people import settings
            from people.store import load_users


            def domains():
                """Pairs of domain and number of users, by domain."""
                users = load_users(settings.load()["file"])
                return sorted(Counter(user["email"].partition("@")[2] for user in users).items())
            '''}),
]
EXPORT.append(("Export the users", {
    "people/export.py": '''
        """Writes users for other programs."""

        import csv


        def write_users(users, path, separator):
            with open(path, "w", newline="") as file:
                table = csv.writer(file, delimiter=separator, lineterminator="\\n")
                table.writerow(["name", "email"])
                table.writerows([user["name"], user["email"]] for user in users)
            return len(users)
        ''',
    "people/settings.py": BASE["people/settings.py"].replace(
        '"people.json",\n', '"people.json",\n            "separator": ";",\n'),
    "people/cli.py": EXPORT[0][1]["people/cli.py"]
    .replace("from people.store import", "from people.domains import domains\n        from people.export import write_users\n"
             "        from people.store import")
    .replace('commands.add_parser("list")', 'commands.add_parser("list")\n            commands.add_parser("count")\n'
             '            exporting = commands.add_parser("export")\n            exporting.add_argument("target")')
    .replace('user["email"])\n', 'user["email"])\n'
             '            elif options.command == "count":\n                for domain, count in domains():\n'
             '                    print(domain, count)\n            else:\n'
             '                print(write_users(users, options.target, values["separator"]))\n')}))


def build(root):
    new_repository(root)
    write(root, BASE)
    git(root, "add", ".")
    git(root, "commit", "-qm", "List people")
    git(root, "branch", "export")
    day = 1
    for branch, commits in (("export", EXPORT), ("main", MAIN)):
        git(root, "checkout", "-q", branch)
        for message, files in commits:
            write(root, files)
            git(root, "add", ".")
            git(root, "commit", "-qm", message, day=day)
            day += 1
    git(root, "merge", "export", day=day, fine=(1,))


def solve(root):
    new, old = MAIN[1][1], EXPORT[2][1]
    write(root, {
        "people/settings.py": new["people/settings.py"].replace(
            '"utf-8",\n', '"utf-8",\n            "separator": ";",\n'),
        "people/store.py": new["people/store.py"].replace(
            '{"name": user["name"]}', '{"name": user["name"], "email": user["email"]}'),
        "people/cli.py": old["people/cli.py"].replace("load_users", "read_users")
        .replace('commands.add_parser("list")\n', 'commands.add_parser("list").add_argument("--all", action="store_true")\n')
        .replace('"target")\n', '"target")\n            exporting.add_argument("--all", action="store_true")\n')
        .replace("users = read_users(values", 'everybody = getattr(options, "all", False)\n            users = read_users(values')
        .replace('values["file"])', 'values["file"], not everybody, values["encoding"])')
        .replace('values["separator"])', 'values["separator"], values["encoding"])'),
        "people/export.py": old["people/export.py"].replace("separator):", "separator, encoding):")
        .replace('newline="")', 'newline="", encoding=encoding)'),
        "people/domains.py": EXPORT[1][1]["people/domains.py"]
        .replace("import load_users", "import read_users").replace(
            'users = load_users(settings.load()["file"])',
            'values = settings.load()\n                users = read_users(values["file"], encoding=values["encoding"])')})
    git(root, "add", ".")
    git(root, "commit", "-qm", "Merge branch 'export'", day=9)


HIDDEN = r'''
import contextlib, inspect, io, json, os, tempfile
from pathlib import Path
from people import settings, store
from people.cli import main

def call(*arguments):
    text = io.StringIO()
    with contextlib.redirect_stdout(text):
        main(list(arguments))
    return text.getvalue()

found = {"order of settings": list(settings.DEFAULTS), "old name": hasattr(store, "load_users"),
    "read_users": [len(store.read_users("people.json")), len(store.read_users("people.json", False)),
                   len(store.read_users("people.json", active_only=False))]}
people = [{"name": "Zoë", "email": "zoe@example.org", "active": True},
          {"name": "Bo; Jr", "email": "bo@example.com", "active": False},
          {"name": "Ann", "email": "ann@example.com"}]
for name, chosen in (("plain", {}), ("latin", {"encoding": "latin-1", "separator": ","})):
    os.chdir(tempfile.mkdtemp())
    code = chosen.get("encoding", "utf-8")
    if chosen:
        Path("settings.json").write_text(json.dumps(chosen))
    Path("people.json").write_bytes(json.dumps(people, ensure_ascii=False).encode(code))
    found[name] = [call("list"), call("list", "--all"), call("count"), call("export", "a.csv").strip(),
                   call("export", "--all", "b.csv").strip()]
    found[name + " files"] = [Path(file).read_bytes().decode(code).splitlines() for file in ("a.csv", "b.csv")]
print(json.dumps(found))
'''
LISTS = [
    "Ann ann@example.com\nZoë zoe@example.org\n",
    "Ann ann@example.com\nBo; Jr bo@example.com\nZoë zoe@example.org\n", "example.com 1\nexample.org 1\n", "2", "3"]
WANTED = {
    "order of settings": ["file", "encoding", "separator"], "old name": False, "read_users": [2, 3, 3],
    "plain": LISTS, "latin": LISTS,
    "plain files": [
        ["name;email", "Ann;ann@example.com", "Zoë;zoe@example.org"],
        ["name;email", "Ann;ann@example.com", '"Bo; Jr";bo@example.com', "Zoë;zoe@example.org"]],
    "latin files": [
        ["name,email", "Ann,ann@example.com", "Zoë,zoe@example.org"],
        ["name,email", "Ann,ann@example.com", "Bo; Jr,bo@example.com", "Zoë,zoe@example.org"]],
}


def check(root):
    need((Path(root) / ".git").is_dir(), "the repository is gone")
    need(not (Path(root) / ".git/MERGE_HEAD").exists(), "the merge is not finished")
    same(git(root, "symbolic-ref", "--short", "HEAD"), "main", "the branch")
    same(git(root, "log", "--first-parent", "--format=%s", "HEAD~1"), f"{MAIN[1][0]}\n{MAIN[0][0]}\nList people",
         "commits of main below the merge")
    same(git(root, "log", "--first-parent", "--format=%s", "HEAD^2", fine=(0, 128)),
         "\n".join([message for message, _ in reversed(EXPORT)] + ["List people"]), "the second parent of the merge")
    same(git(root, "status", "--porcelain"), "", "uncommitted files")
    for name in git(root, "ls-files").splitlines():
        text = read(root, name)
        need(not any(mark in text for mark in ("<<<<<<<", ">>>>>>>")), f"{name} has a mark of a conflict")
    same(run(["python3", "-B", "-m", "people.cli", "list"], root).stdout, "Ann ann@example.com\nZoë zoe@example.org\n",
         "the command list")
    cases(probe(root, HIDDEN), WANTED)


if __name__ == "__main__":
    main(globals())
