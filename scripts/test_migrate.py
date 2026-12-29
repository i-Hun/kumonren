"""Check migration checksum continuity without a database or network."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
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


if __name__ == "__main__":
    unittest.main()
