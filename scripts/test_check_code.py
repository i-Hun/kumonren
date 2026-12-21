#!/usr/bin/env python3
"""Every rule of check_code.py must turn red on a broken tree."""

import shutil
import tempfile
import unittest
from pathlib import Path

from check_code import Checker

RULES = Path(__file__).with_name("code_rules.toml")
GOOD = {
    "packages/a/gleam.toml": 'name = "a"\n[dependencies]\npog = "1"\n',
    "packages/a/src/a.gleam": "import a/one/handler\n",
    "packages/a/src/a/domain.gleam": "import gleam/list\n// panic in a comment is fine\n",
    "packages/a/src/a/one/handler.gleam": 'import a/domain\nconst x = "let assert"\n',
    "packages/a/src/a/one/sql/find.sql": "with b as (select 1) select x from a.t join b on true for update;",
    "packages/a/test/a/one_test.gleam": "",
    "packages/b/gleam.toml": 'name = "b"\n[dependencies]\na = { path = "../a" }\n',
    "packages/b/src/b.gleam": "import a\n",
    "apps/hub/gleam.toml": 'name = "hub"\n[dependencies]\n',
    "apps/hub/src/hub.gleam": 'pub fn main() { panic as "stop" }\n',
    "apps/hub/src/hub/config.gleam": "import envoy\n",
    "migrations/0001_a.sql": "create schema a; create table a.t (id int);",
}
BROKEN = [
    ("Erlang source", "packages/a/src/a_ffi.erl", "", "only Gleam"),
    ("external function", "packages/a/src/a/x.gleam", '@external(erlang, "a", "b")\nfn f() -> Nil', "@external"),
    ("let assert", "packages/a/src/a/x.gleam", "fn f() { let assert Ok(x) = y }", "let assert"),
    ("panic outside main", "apps/hub/src/hub/x.gleam", "fn f() { panic }", "panic"),
    ("SQL in Gleam", "packages/a/src/a/x.gleam", 'fn f() { pog.query("select 1") }', "squirrel"),
    ("long file", "packages/a/src/a/x.gleam", "\n" * 401, "longer than"),
    ("foreign internals", "packages/b/src/b/x.gleam", "import a/domain\n", "not its internal"),
    ("impure domain", "packages/a/src/a/domain.gleam", "import pog\n", "must not depend on pog"),
    ("handler knows its adapter", "packages/a/src/a/one/handler.gleam", "import a/one/postgres\n", "must not depend"),
    ("slice imports slice", "packages/a/src/a/two/x.gleam", "import a/one/handler\n", "must not import slice one"),
    ("environment read", "packages/a/src/a/x.gleam", "import envoy\n", "environment"),
    ("unknown dependency", "packages/b/gleam.toml", 'name = "b"\n[dependencies]\nleftpad = "1"\n', "not an allowed"),
    ("foreign table", "packages/a/src/a/one/sql/find.sql", "select 1 from b.t;", "does not belong to a"),
    ("table without schema", "packages/a/src/a/one/sql/find.sql", "delete from t;", "need their schema"),
    ("migration without owner", "migrations/0002_misc.sql", "select 1;", "name it"),
    ("slice without a test", "packages/a/src/a/two/handler.gleam", "", "slice without"),
    ("long AGENTS.md", "AGENTS.md", "word " * 701, "the limit is"),
]


class CheckerTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        for name, text in GOOD.items():
            self.write(name, text)
        self.write("scripts/code_rules.toml", RULES.read_text())

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def test_good_tree_is_green(self):
        self.assertEqual(Checker(self.root).run(), [])

    def test_each_violation_is_red(self):
        for title, name, text, expected in BROKEN:
            with self.subTest(title):
                self.write(name, text)
                found = Checker(self.root).run()
                self.assertTrue(any(expected in line for line in found), found)
                if name in GOOD:
                    self.write(name, GOOD[name])
                else:
                    (self.root / name).unlink()


if __name__ == "__main__":
    unittest.main()
