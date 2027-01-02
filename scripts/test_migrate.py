"""Check migration checksum continuity and waiting for locks.

Real database tests need psql and DATABASE_URL of a server where the role may
create databases and roles.
"""

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from urllib.parse import urlsplit, urlunsplit


ROOT = Path(__file__).resolve().parents[1]
SERVER = os.environ.get("DATABASE_URL")
NAME = "0086_history__erasure.sql"
LEGACY = "030a0f48ca1376b94e5ebdbcae8a433f6d7d2968e9516ed3050c7dafd8ebe3e2"

# Stand in for the locked schema_migration lookup and insert. Record the bytes
# included by psql so the test can distinguish applying a file from skipping it.
PSQL = r'''
import hashlib
import json
import os
from pathlib import Path
import sys

sql = sys.stdin.read()
with open(os.environ["MIGRATION_STATE"] + ".calls", "a") as calls:
    calls.write(json.dumps([sys.argv[1], os.environ.get("PGPASSWORD", "")]) + "\n")
if "create table if not exists public.schema_migration" in sql:
    sys.exit(0)
args = sys.argv[1:]
variables = dict(args[i + 1].split("=", 1) for i, arg in enumerate(args)
                 if arg == "-v")
name, checksum = variables["name"], variables["sum"]
state_path = Path(os.environ["MIGRATION_STATE"])
state = json.loads(state_path.read_text())
if name not in state:
    assert r"\i :file" in sql
    raw = hashlib.sha256(Path(variables["file"]).read_bytes()).hexdigest()
    state[name] = {"checksum": checksum, "applied": raw}
    state_path.write_text(json.dumps(state))
    print("applied")
elif state[name]["checksum"] != checksum:
    print("edited")
'''


def digest(data):
    return hashlib.sha256(data).hexdigest()


class MigrationChecksumTest(unittest.TestCase):
    def setUp(self):
        self.work = Path(self.enterContext(tempfile.TemporaryDirectory(dir=ROOT)))
        self.migrations = self.work / "migrations"
        self.migrations.mkdir()
        self.state = self.work / "schema_migration.json"
        self.state.write_text("{}")
        psql = self.work / "psql"
        psql.write_text(f"#!{sys.executable}\n{PSQL}")
        psql.chmod(0o700)
        self.env = dict(os.environ, DATABASE_URL="unused-by-fixture",
                        MIGRATION_STATE=str(self.state), PATH=f"{self.work}:{os.environ['PATH']}")
        self.sanitized = (ROOT / "migrations" / NAME).read_bytes()

    def run_migrations(self):
        return subprocess.run(["sh", str(ROOT / "scripts/migrate.sh"), str(self.migrations)],
                              env=self.env, capture_output=True, text=True, timeout=5)

    def test_exact_legacy_bytes_are_accepted_by_packaged_runner(self):
        runner = self.work / "scripts" / "migrate.sh"
        runner.parent.mkdir()
        runner.write_bytes((ROOT / "scripts/migrate.sh").read_bytes())
        legacy = b"-- Example old comment.\nselect 1;\n"
        sanitized = b"-- Example new comment.\nselect 1;\n"
        name = "9001_scenario__example.sql"
        (self.migrations / "legacy-checksums").write_text(
            f"{name} {digest(sanitized)} {digest(legacy)}\n")
        (self.migrations / name).write_bytes(legacy)
        previous = json.dumps({name: {"checksum": digest(legacy), "applied": digest(legacy)}})
        self.state.write_text(previous)
        result = subprocess.run(["sh", str(runner)], env=self.env,
                                capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertEqual(self.state.read_text(), previous)

    def test_sanitized_file_is_accepted_for_existing_database(self):
        previous = json.dumps({NAME: {"checksum": LEGACY, "applied": LEGACY}})
        self.state.write_text(previous)
        (self.migrations / NAME).write_bytes(self.sanitized)
        result = self.run_migrations()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertEqual(self.state.read_text(), previous)

    def test_fresh_install_keeps_legacy_checksum_for_rollback(self):
        (self.migrations / NAME).write_bytes(self.sanitized)
        result = self.run_migrations()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, f"applied {NAME}\n")
        self.assertEqual(json.loads(self.state.read_text()), {
            NAME: {"checksum": LEGACY, "applied": digest(self.sanitized)},
        })

    def test_password_goes_by_the_environment(self):
        # Anybody on the machine may read the arguments of a process.
        (self.migrations / NAME).write_bytes(self.sanitized)
        cases = {
            "postgres://db/kumonren": ("postgres://db/kumonren", "kept"),
            "postgres://db/kumonren?options=a:b@c": ("postgres://db/kumonren?options=a:b@c", "kept"),
            "postgres://me@db/kumonren": ("postgres://me@db/kumonren", "kept"),
            "postgres://me:@db/kumonren": ("postgres://me:@db/kumonren", "kept"),
            "host=db password=a:b@c": ("host=db password=a:b@c", "kept"),
            "postgres://me:word@db:5432/kumonren?sslmode=require":
                ("postgres://me@db:5432/kumonren?sslmode=require", "word"),
            "postgres://me:a%3Ab%40%25\\c%2fd%C3%a9 'e@db/kumonren":
                ("postgres://me@db/kumonren", "a:b@%\\c/d\u00e9 'e"),
            # Only the two schemes of libpq make an address.
            "dbname=a://me:b@c": ("dbname=a://me:b@c", "kept"),
            "postgresql://me:c@db/kumonren": ("postgresql://me@db/kumonren", "c"),
            # libpq ends the login at "/" only, so "?" may stand in a password.
            "postgres://me:a?b@db/kumonren": ("postgres://me@db/kumonren", "a?b"),
        }
        calls = Path(f"{self.state}.calls")
        for address, (shown, password) in cases.items():
            with self.subTest(address=address):
                calls.unlink(missing_ok=True)
                self.env.update(DATABASE_URL=address, PGPASSWORD="kept")
                result = self.run_migrations()
                self.assertEqual(result.returncode, 0, result.stderr)
                seen = [json.loads(line) for line in calls.read_text().splitlines()]
                self.assertEqual(seen, [[shown, password]] * 2)

    def test_changed_sql_or_comment_is_rejected(self):
        previous = json.dumps({NAME: {"checksum": LEGACY, "applied": LEGACY}})
        self.state.write_text(previous)
        for change in (b"\nselect 42;\n", b"\n-- Another edit.\n"):
            with self.subTest(change=change):
                changed = self.sanitized + change
                (self.migrations / NAME).write_bytes(changed)
                (self.migrations / "legacy-checksums").write_text(
                    f"{NAME} {digest(changed)} {LEGACY}\n")
                result = self.run_migrations()
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn(f"{NAME} was edited after it was applied", result.stderr)
                self.assertEqual(self.state.read_text(), previous)

    def test_checksum_failure_does_not_apply_a_file(self):
        sha256sum = self.work / "sha256sum"
        sha256sum.write_text("#!/bin/sh\nexit 1\n")
        sha256sum.chmod(0o700)
        (self.migrations / NAME).write_bytes(self.sanitized)
        result = self.run_migrations()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.state.read_text(), "{}")

    def test_ledger_listing_uses_shipped_exact_alias_without_accessing_database(self):
        env = self.env.copy()
        del env["DATABASE_URL"]
        (self.work / "psql").write_text('#!/bin/sh\nprintf called >"$MIGRATION_STATE"\nexit 1\n')
        migrated = self.migrations / NAME
        migrated.write_bytes(self.sanitized)
        copied = "9001_history__copy.sql"
        (self.migrations / copied).write_bytes(self.sanitized)

        def listing():
            return subprocess.run(
                ["sh", str(ROOT / "scripts/migrate.sh"), "--list-ledger", str(self.migrations)],
                env=env, capture_output=True, text=True, timeout=5)

        result = listing()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [
            f"{LEGACY} {NAME}", f"{digest(self.sanitized)} {copied}",
        ])

        changed = self.sanitized + b"\n-- Another edit.\n"
        migrated.write_bytes(changed)
        (self.migrations / "legacy-checksums").write_text(f"{NAME} {digest(changed)} {LEGACY}\n")
        result = listing()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [
            f"{digest(changed)} {NAME}", f"{digest(self.sanitized)} {copied}",
        ])
        self.assertEqual(self.state.read_text(), "{}")

    def test_unlisted_migrations_use_raw_checksum_even_with_approved_bytes(self):
        ordinary = {"9001_scenario__added.sql": b"select 1;\n",
                    "9002_history__copy.sql": self.sanitized}
        for name, contents in ordinary.items():
            (self.migrations / name).write_bytes(contents)
        result = self.run_migrations()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.state.read_text()), {
            name: {"checksum": digest(contents), "applied": digest(contents)}
            for name, contents in ordinary.items()
        })

    def refusing(self, times, error):
        """psql fails so often, then it works. Pauses take no time and are counted."""
        psql = self.work / "psql"
        psql.rename(self.work / "working-psql")
        psql.write_text(f"""#!/bin/sh
case "$*" in *name=*) ;; *) exit 0 ;; esac
echo try >>"{self.work}/tries"
[ "$(wc -l <"{self.work}/tries")" -gt {times} ] && exec "{self.work}/working-psql" "$@"
echo 'psql:file.sql:1: ERROR:  {error}' >&2
exit 3
""")
        psql.chmod(0o700)
        (self.work / "sleep").write_text(f'#!/bin/sh\necho "$1" >>"{self.work}/pauses"\n')
        (self.work / "sleep").chmod(0o700)
        (self.migrations / "9001_scenario__example.sql").write_text("select 1;\n")

    def lines(self, name):
        path = self.work / name
        return path.read_text().splitlines() if path.exists() else []

    LOCKED = "55P03: canceling statement due to lock timeout"

    def test_a_file_that_gets_no_lock_is_tried_again(self):
        self.refusing(2, self.LOCKED)
        result = self.run_migrations()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "applied 9001_scenario__example.sql\n")
        self.assertEqual(len(self.lines("tries")), 3)
        self.assertEqual(len(self.lines("pauses")), 2)

    def test_waiting_for_a_lock_ends(self):
        self.refusing(1000, self.LOCKED)
        result = self.run_migrations()
        self.assertEqual(result.returncode, 1)
        self.assertIn(self.LOCKED, result.stderr)
        self.assertIn("9001_scenario__example.sql got no lock", result.stderr)
        self.assertEqual(self.state.read_text(), "{}")

    def test_another_failure_is_not_repeated(self):
        self.refusing(1000, "42601: syntax error")
        result = self.run_migrations()
        self.assertEqual(result.returncode, 1)
        self.assertIn("42601: syntax error", result.stderr)
        self.assertEqual(len(self.lines("tries")), 1)


@unittest.skipUnless(SERVER and shutil.which("psql"), "needs psql and DATABASE_URL")
class MigrationLockTest(unittest.TestCase):
    def setUp(self):
        name = f"migrate_{os.getpid()}"
        self.url = urlunsplit(urlsplit(SERVER)._replace(path=f"/{name}"))
        self.psql(SERVER, f"create database {name}")
        self.addCleanup(self.psql, SERVER, f"drop database {name} with (force)")
        self.migrations = Path(self.enterContext(tempfile.TemporaryDirectory()))

    def psql(self, url, sql):
        return subprocess.run(["psql", url, "-XqAt", "-v", "ON_ERROR_STOP=1", "-c", sql],
                              check=True, capture_output=True, text=True).stdout

    def migrate(self):
        return subprocess.Popen(
            ["sh", str(ROOT / "scripts/migrate.sh"), str(self.migrations)],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
            env=dict(os.environ, DATABASE_URL=self.url))

    def test_hub_can_check_migrations_without_reading_the_ledger(self):
        (self.migrations / NAME).write_text("select 1;\n")
        self.assertEqual(self.migrate().communicate(timeout=20)[0], f"applied {NAME}\n")
        role = f"migration_hub_{os.getpid()}"
        self.assertEqual(self.psql(self.url, f"""
            begin;
            create role {role};
            set local role {role};
            select has_table_privilege('public.schema_migration', 'select'),
                   public.migration_applied('{NAME}'),
                   public.migration_applied('missing.sql');
            rollback;
        """), "f|t|f\n")

    def test_readers_do_not_queue_behind_a_waiting_migration(self):
        (self.migrations / "9001_scenario__one.sql").write_text(
            "do $$ begin raise warning 'told'; end $$;\ncreate table public.one (id int);\n")
        self.assertRegex(self.migrate().communicate(timeout=20)[0],
                         r"(?s)told.*applied 9001_scenario__one.sql\n$")
        # A backup holds such a lock on every table until it ends.
        with subprocess.Popen(["psql", self.url, "-Xq"], stdin=subprocess.PIPE, text=True) as backup:
            backup.stdin.write("begin;\nlock table public.one in access share mode;\n")
            backup.stdin.flush()
            (self.migrations / "9002_scenario__two.sql").write_text(
                "alter table public.one add column two int;\n")
            waits = "select count(*) from pg_locks where not granted"
            migration = self.migrate()
            while self.psql(self.url, waits) == "0\n":
                self.assertIsNone(migration.poll())
            # The hub gives a query five seconds.
            self.psql(self.url, "set statement_timeout = '5s'; select count(two.*) from public.one two")
            backup.stdin.write("commit;\n")
        self.assertRegex(migration.communicate(timeout=30)[0], r"applied 9002_scenario__two.sql\n$")


if __name__ == "__main__":
    unittest.main()
