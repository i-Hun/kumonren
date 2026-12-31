#!/usr/bin/env python3
"""Every rule of check_code.py must turn red on a broken tree."""

import shutil
import tempfile
import unittest
from pathlib import Path

from check_code import Checker
from sql_tables import violations

RULES = Path(__file__).with_name("code_rules.toml")
GOOD = {
    "packages/a/gleam.toml": 'name = "a"\n[dependencies]\npog = "1"\nany_hex_package = "1"\n',
    "packages/a/src/a.gleam": "import a/one/handler\n\npub type Kind {\n  One\n  Two\n}\n",
    "packages/a/src/a/domain.gleam": "import gleam/list\nimport a/shared\n// panic or echo in a comment is fine\n",
    "packages/a/src/a/shared.gleam": "pub fn size() -> Int { 1 }\n",
    "packages/a/src/a/one/handler.gleam": (
        'import a/domain import a / one / postgres\nimport pog.{\n  type Connection,\n} as _\n'
        'const x = "let assert; echo; import envoy"\n// import pog\ntype Card {\n  Card(id: Int)\n}\n'
        'fn run(db: Connection, pog: Card) -> Int { postgres.find(db) + pog.id }\n'
    ),
    "packages/a/src/a/one/postgres.gleam": "import a/one/sql\nimport pog.{type Connection}\n",
    "packages/a/src/a/one/sql.gleam": 'fn f() { pog.query("select 1") }\n',
    "packages/a/src/a/one/sql/find.sql": "with b as (select 1) select x from a.t join b on true for update;",
    "packages/a/build/dev/x.erl": "",
    "packages/a/test/a/one_test.gleam": "import a/domain\npub fn works_test() -> Nil { let assert Ok(_) = f() }\n",
    "packages/b/gleam.toml": 'name = "b"\n[dependencies]\na = { path = "../a" }\n',
    "packages/b/src/b.gleam": "import a\n",
    "packages/ffi/gleam.toml": 'name = "ffi"\n[dependencies]\noban = "2"\n',
    "packages/ffi/src/ffi.gleam": '@external(erlang, "Elixir.Bridge", "start")\npub fn start() -> Nil\n\n@external(erlang, "Elixir.Bridge", "stop")\nfn stop() -> Result(Nil, Nil)\n',
    "packages/ffi/src/bridge.ex": "defmodule Bridge do\nend\n",
    "apps/hub/gleam.toml": 'name = "hub"\n[dependencies]\n',
    "apps/hub/src/hub.gleam": 'pub fn main() -> Nil { panic as "stop" }\n',
    "apps/hub/src/hub/config.gleam": "import envoy\n",
    "migrations/0001_a.sql": "create schema a; create table a.t (id int);",
    "prototypes/old/src/x.erl": "",
    # Types and constructors come unqualified; `_` is fine for what is not ours.
    "packages/a/src/a/kind.gleam": "pub type Kind {\n  One\n  Two(n: Int)\n}\n",
    "packages/a/src/a/listed.gleam": '''import a/kind.{type Kind, One, Two}
import gleam/http

pub fn f(kind: Kind, method: http.Method, text: String) -> Int {
  case kind, method {
    One, http.Get -> 1
    One, _ -> 2
    Two(0), _ -> 3
    Two(_), _ -> 4
  }
  case Ok(text) {
    Ok("a") -> 5
    _ -> 6
  }
}
''',
    "README.md": "short",
}
# A module with one function that takes `x` apart.
WHOLE = "import a/kind\n\nfn f(x: {0}) -> Int {{\n  case x {{\n{1}  }}\n}}\n"
BROKEN = [
    ("unqualified function", "packages/a/src/a/x.gleam", "import gleam/list.{map}\n", "without its module"),
    ("unqualified constant", "packages/a/src/a/x.gleam", "import a/kind.{type Kind, limit}\n", "without its module"),
    ("result without a type", "packages/a/src/a/x.gleam", "pub fn f(a: Int) {\n  a\n}\n", "has no type"),
    ("argument without a type", "packages/a/src/a/x.gleam", "fn f(a, b: Int) -> Int {\n  a + b\n}\n", "has no type"),
    ("error without a type", "packages/a/src/a/x.gleam", "fn f() -> Result(Int, Nil) {\n  g()\n}\n", "give it a type"),
    ("error as text", "packages/a/src/a/x.gleam", "type Run =\n  fn(Int) -> Result(List(Int), String)\n", "give it a type"),
    ("error without a type in a test", "packages/a/test/a/x_test.gleam", "fn f() -> Result(#(Int, Int), Nil) {\n  g()\n}\n", "give it a type"),
    ("catch-all", "packages/a/src/a/x.gleam", WHOLE.format("kind.Kind", "    kind.One -> 1\n    _ -> 2\n"), "constructors of our types"),
    ("catch-all by name", "packages/a/src/a/x.gleam", WHOLE.format("kind.Kind", "    kind.One -> 1\n    other -> g(other)\n"), "constructors of our types"),
    ("catch-all inside a result", "packages/a/src/a/x.gleam", WHOLE.format("Result(kind.Kind, Nil)", "    Ok(kind.One) -> 1\n    _ -> 2\n"), "constructors of our types"),
    ("catch-all in one column", "packages/a/src/a/x.gleam", WHOLE.format("#(kind.Kind, Int)", "    #(kind.One, 1) -> 1\n    #(_, n) -> n\n"), "constructors of our types"),
    ("catch-all after a long pattern", "packages/a/src/a/x.gleam", WHOLE.format("kind.Kind", "    kind.One\n    | kind.Two(1) -> {\n      case x {\n        _ -> 1\n      }\n    }\n    _ -> 2\n"), "constructors of our types"),
    ("catch-all under a comment", "packages/a/src/a/x.gleam", WHOLE.format("kind.Kind", "    kind.One -> 1\n    // The rest.\n    _ -> 2\n"), "constructors of our types"),
    ("catch-all after a commented clause", "packages/a/src/a/x.gleam", WHOLE.format("kind.Kind", "    // One.\n    kind.One -> 1\n    _ -> 2\n"), "constructors of our types"),
    ("catch-all beside a bit array", "packages/a/src/a/x.gleam", WHOLE.format("#(BitArray, kind.Kind)", "    #(<<1, 2>>, kind.One) -> 1\n    #(_, _) -> 2\n"), "constructors of our types"),
    ("catch-all over another package", "packages/b/src/b/x.gleam", "import a\n\nfn f(x: a.Kind) -> Int {\n  case x {\n    a.One -> 1\n    _ -> 2\n  }\n}\n", "constructors of our types"),
    ("unqualified in a test", "packages/a/test/a/x_test.gleam", "import gleam/list.{map}\n", "without its module"),
    ("test without a type", "packages/a/test/a/x_test.gleam", "pub fn x_test() {\n  Nil\n}\n", "has no type"),
    ("catch-all in a test", "packages/a/test/a/x_test.gleam", WHOLE.format("kind.Kind", "    kind.One -> 1\n    _ -> 2\n"), "constructors of our types"),
    ("catch-all over a type of dev", "packages/a/dev/a_tool.gleam", "pub type Tool {\n  Saw\n  Axe\n}\n\nfn f(x: Tool) -> Int {\n  case x {\n    Saw -> 1\n    _ -> 2\n  }\n}\n", "constructors of our types"),
    ("Erlang source", "packages/a/src/a_ffi.erl", "", "our code is Gleam"),
    ("Elixir outside the bridges", "packages/a/src/a_bridge.ex", "", "belongs to the ffi package"),
    ("Elixir in tests of the bridges", "packages/ffi/test/x.ex", "", "belongs to the ffi package"),
    ("Erlang in the bridges", "packages/ffi/src/x.erl", "", "our code is Gleam"),
    ("logic in the bridges", "packages/ffi/src/big.ex", "x\n" * 299, "lines of Elixir in all bridges"),
    ("external function", "packages/a/src/a/x.gleam", '@external(erlang, "a", "b")\nfn f() -> Nil', "@external"),
    ("let assert", "packages/a/src/a/x.gleam", "fn f() { let assert Ok(x) = y }", "let assert"),
    ("panic outside main", "apps/hub/src/hub/x.gleam", "fn f() { panic }", "panic"),
    ("SQL in Gleam", "packages/a/src/a/x.gleam", 'fn f() { pog.query("select 1") }', "squirrel"),
    ("long file", "packages/a/src/a/x.gleam", "\n" * 401, "longer than"),
    ("foreign internals", "packages/b/src/b/x.gleam", "import a/domain\n", "not its internal"),
    ("impure domain", "packages/a/src/a/domain.gleam", "import pog\n", "must not depend on pog"),
    ("domain imports postgres", "packages/a/src/a/domain.gleam", "import a/one/postgres\n", "must not depend"),
    ("domain imports SQL", "packages/a/src/a/domain.gleam", "import a/one/sql\n", "must not depend"),
    ("ports import postgres", "packages/a/src/a/ports.gleam", "import a/one/postgres\n", "must not depend"),
    ("ports import SQL", "packages/a/src/a/ports.gleam", "import a/one/sql\n", "must not depend"),
    ("domain imports handler", "packages/a/src/a/domain.gleam", "import a/one/handler\n", "must not depend"),
    ("ports import handler", "packages/a/src/a/ports.gleam", "import a/one/handler\n", "must not depend"),
    ("handler imports another slice's postgres", "packages/a/src/a/one/handler.gleam", "import a/two/postgres\n", "must not import slice two"),
    ("handler imports foreign postgres", "packages/a/src/a/one/handler.gleam", "import b/one/postgres\n", "not its internal"),
    ("handler imports external IO", "packages/a/src/a/one/handler.gleam", "import gleam/http\n", "must not depend"),
    ("handler imports SQL directly", "packages/a/src/a/one/handler.gleam", "import a/one/sql\n", "must not depend"),
    ("handler imports package-level postgres", "packages/a/src/a/one/handler.gleam", "import a/postgres\n", "must not depend on a/postgres"),
    ("nested handler imports postgres", "packages/a/src/a/one/nested/handler.gleam", "import a/one/postgres\n", "must not depend"),
    ("handler imports bare pog", "packages/a/src/a/one/handler.gleam", "import pog\n", "must not depend"),
    ("handler keeps the pog qualifier", "packages/a/src/a/one/handler.gleam", "import pog.{type Connection}\n", "must not depend on pog"),
    ("handler discards a bare pog import", "packages/a/src/a/one/handler.gleam", "import pog as _\n", "must not depend on pog"),
    ("handler discards pog but imports a function", "packages/a/src/a/one/handler.gleam", "import pog.{type Connection, transaction} as _\n", "must not depend on pog"),
    ("handler discards pog but imports another type", "packages/a/src/a/one/handler.gleam", "import pog.{type Query} as _\n", "must not depend on pog"),
    ("handler aliases pog", "packages/a/src/a/one/handler.gleam", "import pog.{type Connection} as db\n", "must not depend"),
    ("handler imports pog function", "packages/a/src/a/one/handler.gleam", "import pog.{\n  type Connection,\n  transaction,\n}\n", "must not depend"),
    ("handler calls pog", "packages/a/src/a/one/handler.gleam", "import pog.{type Connection}\nfn run(db: Connection) -> Int { pog.transaction(db) }\n", "must not depend"),
    ("handler imports other pog type", "packages/a/src/a/one/handler.gleam", "import pog.{type Query}\n", "must not depend"),
    ("domain imports connection type", "packages/a/src/a/domain.gleam", "import pog.{type Connection}\n", "must not depend"),
    ("slice imports slice", "packages/a/src/a/two/x.gleam", "import a/one/handler\n", "must not import slice one"),
    ("environment read", "packages/a/src/a/x.gleam", "import envoy\n", "environment"),
    ("dependency without a checksum", "packages/b/gleam.toml", 'name = "b"\n[dependencies]\nx = { git = "https://x", ref = "1" }\n', "from Hex"),
    ("foreign table", "packages/a/src/a/one/sql/find.sql", "select 1 from b.t;", "does not belong to a"),
    ("table without schema", "packages/a/src/a/one/sql/find.sql", "delete from t;", "need their schema"),
    ("migration without owner", "migrations/0002_misc.sql", "select 1;", "name it"),
    ("slice without a test", "packages/a/src/a/two/handler.gleam", "", "slice without"),
    ("empty slice test", "packages/a/test/a/one_test.gleam", "", "slice without"),
    ("Erlang outside projects", "scripts/x.erl", "", "our code is Gleam"),
    ("Erlang in a directory named build", "packages/a/src/build/x.erl", "", "our code is Gleam"),
    ("Gleam outside projects", "tools/x.gleam", "", "Gleam code lives in"),
    ("project outside apps and packages", "tools/x/gleam.toml", 'name = "x"', "a project is"),
    ("SQL outside slices", "packages/a/src/a/find.sql", "select 1;", "SQL lives in"),
    ("hand-written sql.gleam", "packages/a/src/a/two/sql.gleam", "", "generated by squirrel"),
    ("assert in src", "packages/a/src/a/x.gleam", "fn f() { assert x == 1 }", "no `assert`"),
    ("forgotten debug output", "packages/a/src/a/x.gleam", "fn f() { g() |> echo |> h }", "no `echo`"),
    ("debug output in main", "apps/hub/src/hub.gleam", "pub fn main() { echo 1 }", "no `echo`"),
    ("pog under another name", "packages/a/src/a/x.gleam", "import pog as p\n", "under its own name"),
    ("pog function without its name", "packages/a/src/a/x.gleam", "import pog.{type Connection, query}\n", "under its own name"),
    ("test uses foreign internals", "packages/b/test/b_test.gleam", "import a/domain\n", "not its internal"),
    ("external function in a test", "packages/b/test/b_test.gleam", '@external(erlang, "a", "b")\nfn f() -> Nil', "@external"),
    ("document without a limit", "docs/NEW.md", "short", "needs a word limit"),
    ("long AGENTS.md", "AGENTS.md", "word " * 701, "the limit is"),
]

# Package `a` runs them; `b` is another package, `x` is unknown.
GOOD_SQL = [
    """create function a.refuse() returns trigger language plpgsql as $$
       begin if tg_op = 'DELETE' then raise exception 'read only'; end if; return null; end $$;
       create trigger only_append before update or delete on a.t for each row execute function a.refuse()""",
    "select x from a.t, a.u where x in (1,2)",
    "select x, y from a.t t join a.u on (t.x, 1) = (u.x, 2), a.w order by x, y",
    "with b1 as (select 1), c(x, y) as (select 1, 2) select * from b1, c",
    "with b1 as materialized (select 1) select * from b1",
    "select extract(epoch from created_at), trim(both from x), substring(x from 1) from a.t",
    "select * from a.t where x is distinct from y and x is not distinct from z",
    "select * from unnest($1::text[]) as u(x, y), a.t for update of t skip locked",
    "select * from a.t for no key update nowait",
    "insert into a.t (x, y) values ($1, $2) on conflict (x) do update set y = excluded.y, z = 1 returning x, y",
    "update a.t set x = 1, y = 2 from a.u where t.id = u.id",
    "delete from a.t using a.u where true",
    "create table if not exists a.t (id int references a.u (id) on delete cascade on update cascade, type text, x int)",
    "alter table a.t add column x int, add column y int",
    "create unique index i on a.t (x, y); create index concurrently on a.t using gin (x)",
    "create view a.v as select t.x from a.t join a.u on u.x = t.x",
    "create schema a; create type a.k as enum ('x', 'y')",
    "select 'from b.t', 'it''s b.t' -- b.t",
    "select /* b.t /* nested */ b.t */ 1",
    "select e'\\' b.t' from a.t",
    "select * from (select x, y from a.t) s, lateral (select 1) z",
    "select * from (a.t join a.u on true)",
    "truncate a.t, a.u; drop table if exists a.t, a.u",
    "merge into a.t using a.u on t.x = u.x when matched then update set x = 1, y = 2",
    "comment on table a.t is 'x'; comment on column a.t.x is 'y'; grant select on a.t to r; revoke all on a.t from r",
    "select type, schema_name from a.t",
    "create trigger g before update or insert on a.t for each row execute function a.f()",
    "select count(*) filter (where x > 1), row_number() over (partition by x order by y, z) from a.t limit 1 offset 2",
]
BAD_SQL = [
    "create function a.f() returns int as 'select 1 from x.t' language sql",
    "do 'begin delete from b.t; end'",
    "do language plpgsql 'begin delete from b.t; end'",
    "do $$ begin execute 'delete from ' || 'b.t'; end $$",
    "do $$ begin if true then update x.t set y = 1; end if; end $$",
    "do $$ begin delete from a.t using x.t; end $$",
    "do $$ begin for r in select 1 from x.t loop truncate x.t; end loop; end $$",
    "select 1 from a.t, b.t",
    "select 1 from a.t, public.t",
    "select 1 from a.t, t",
    'select 1 from "b"."t"',
    'select 1 from a.t join "b".t on true',
    "truncate b.t",
    "truncate table a.t, x.t",
    "truncate t",
    "select 1 from b . t",
    "select 1 from/**/b.t",
    "select 1 from b2.t",
    "select distinct from x.t",
    "table x.t",
    "lock table a.t, x.t",
    "copy x.t to stdout",
    "select * from (a.t join x.t on true)",
    "select * from (a.t join a.u on true, x.t)",
    "select * from a.t join a.u on x in (1, 2), x.t",
    "select * from a.t left join lateral x.t on true",
    "do $$ begin delete from b.t; end $$",
    "create function a.f() returns int as $x$ select 1 from x.t $x$ language sql",
    "set search_path = b",
    "create index on x.t (x)",
    "create trigger g before update on x.t for each row execute function a.f()",
    "drop table a.t, x.t",
    "drop view x.v",
    "create view v as select 1",
    "create type x.k as enum ('x')",
    "alter table x.t add x int",
    "delete from a.t using x.t",
    "merge into a.t using x.t on true when matched then delete",
    "update a.t set x = 1 from x.t",
    "insert into t (x) values (1)",
    "create table a.t (x int references x.t (id))",
    "create schema b",
    "alter table a.t set schema x",
    "grant select on x.t to r",
    "select $1::b.kind",
    "select b.f()",
    "select * from x.f()",
    "with c as (select * from x.t) select 1",
    "select e'\\'' , x from x.t --'",
    "explain select 1 from x.t",
    "select exists (select from x.t)",
    "select * from only (x.t)",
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

    def test_import_guards_use_the_whole_path_and_report_the_import_line(self):
        handler = "packages/a/src/a/one/handler.gleam"
        domain = "packages/a/src/a/domain.gleam"
        adapter = "packages/a/src/a/one/postgres.gleam"
        for name, text, line, expected in (
            (handler, "import a/one/postgres import pog\n", 1, "must not depend on pog"),
            (handler, "import a/one/postgres import gleam / http\n", 1, "must not depend on gleam/http"),
            (domain, "\nimport a/one/\n  handler\n", 2, "must not depend on a/one/handler"),
            (domain, "import a / one / sql\n", 1, "must not depend on a/one/sql"),
            (handler, "import a / two/ postgres\n", 1, "must not import slice two"),
            (adapter, "import a/one/sql import pog.{type Connection}\n  as p\n", 1, "under its own name"),
            (adapter, "import a/one/sql import pog.{query}\n", 1, "under its own name"),
            ("packages/b/test/b_test.gleam", "import a import a / one / postgres\n", 1, "not its internal a/one/postgres"),
        ):
            with self.subTest(text=text):
                self.write(name, text)
                reports = Checker(self.root).run()
                self.assertTrue(any(report.startswith(f"{name}:{line}: ") and expected in report
                                    for report in reports), reports)
                if name in GOOD:
                    self.write(name, GOOD[name])
                else:
                    (self.root / name).unlink()

    def test_value_imports_and_postgres_seeds(self):
        src = "packages/a/src/"
        self.write(src + "a.gleam", GOOD[src + "a.gleam"] + "pub fn read() -> Int { 1 }\n")
        annotations = ('type Alias = fn(entry.Kind) -> List(entry.Kind)\n'
                       'fn same(x: entry.Kind) -> entry.Kind { let y: entry.Kind = x\n y }\n'
                       '// entry.Kind\nconst example = "entry.read()"\n')
        for statement, other, effect in (
            ("a/db_types", "", True),
            ("a/one/sql", "", True),
            ("a/db_types.{type Kind}", "type Alias = Kind\n", False),
            ("a/db_types.{type Kind} as _", "type Alias = Kind\n", False),
            ("a.{\n  type Kind,\n}", "type Alias = Kind\n", False),
            ("a.{type Kind} as entry", annotations, False),
            ("a.{type Kind} as entry", "fn get() -> Int { entry.read() }\n", True),
            ("a/db_types.{type Kind} as entry", "const size = entry.size\n", True),
            ("a/db_types.{type Kind} as entry", "fn get() -> Int { entry.read() }\n", True),
            ("a/db_types.{type Kind} as entry", "fn make() -> Box { Box(inner: entry.Kind) }\n", True),
            ("a/db_types.{type Kind, Kind} as _", "", True),
            ("pog", "", True),
            ("pog.{type Connection}", "pub type Shared = Connection\n", False),
            ("pog.{type Connection} as _", "// import a/one/sql\npub type Shared = Connection\n", False),
            ("pog.{type Connection}", "pub type Shared = pog.Connection\n", False),
            ("pog.{type Connection}", "fn run(db: Connection) -> Int { pog.transaction(db) }\n", True),
        ):
            with self.subTest(statement=statement, use=other):
                from_driver = statement.startswith("pog")
                declaration = f"import {statement}\n{other}"
                self.write(src + "a/db_types.gleam", declaration if from_driver else "import pog\npub type Kind { Kind }\n")
                self.write(src + "a/shared.gleam", "import a/db_types\n" if from_driver else declaration)
                self.write(src + "a/domain.gleam", declaration if statement == "a/db_types.{type Kind}" else "\nimport a/shared\n")
                expected = [f"{src}a/domain.gleam:2: domain.gleam must not depend on a/shared"] if effect else []
                self.assertEqual(Checker(self.root).run(), expected)

    def test_graph_resolves_source_and_follows_cycles_across_multiple_roots(self):
        src = "packages/a/src/"
        self.write("packages/b/src/gleam/foreign_helper.gleam", "import pog\n")
        self.write("packages/a/dev/gleam/dev_helper.gleam", "import pog\n")
        self.write(src + "gleam/local_helper.gleam", "import a/shared import a/two/postgres\n")
        self.write(src + "a/two/postgres.gleam", "import pog\n")
        self.write(src + "a/domain.gleam", "import gleam/local_helper import gleam/foreign_helper import gleam/dev_helper\n")
        self.write(src + "a/shared.gleam", "import gleam/local_helper import facade\n")
        self.write(src + "facade.gleam", "import a\n")
        self.write(src + "a/another/domain.gleam", "import a/shared\n")
        self.assertEqual(Checker(self.root).run(), [
            f"{src}a/another/domain.gleam:1: domain.gleam must not depend on a/shared",
            f"{src}a/domain.gleam:1: domain.gleam must not depend on gleam/local_helper",
            f"{src}a/one/handler.gleam:1: handler.gleam must not depend on a/domain: reaches persistence in slice two",
        ])

    def test_handlers_can_reach_shared_and_own_but_not_sibling_persistence(self):
        src, handler = "packages/a/src/", "a/one/handler"
        for module, code in {
            handler: "import a/shared import a/one/postgres import a/removal",
            "a/domain": "", "a/ports": "import a/removal", "a/removal": "import a/postgres",
            "a/postgres": "import a/sql",
            "a/two/handler": "import a/two/postgres", "a/two/postgres": "import a/two/sql",
            "a/two/records": "import pog", "a/two/sql": "", "a/sql": "",
        }.items():
            self.write(src + module + ".gleam", code + "\n")
        for name in ("a/two", "a"):
            self.write(f"{src}{name}/sql/find.sql", "select 1 from a.t;\n")
        self.write("packages/a/test/a/two_test.gleam", "pub fn works_test() -> Nil { Nil }\n")
        violation = f"{src}{handler}.gleam:1: handler.gleam must not depend on a/shared: reaches persistence in slice two"
        siblings = ("a/two/postgres", "a/two/records", "a/two/sql")
        for dependency in ("a/removal", "a/one/postgres", "a/two/postgres.{type Row}", *siblings):
            with self.subTest(dependency=dependency):
                self.write(src + "a/shared.gleam", f"import {dependency}\n")
                self.assertEqual(Checker(self.root).run(), [violation] if dependency in siblings else [])

    def test_handler_cannot_reach_nested_sql_without_a_sibling_handler(self):
        src = "packages/a/src/"
        handler = src + "a/one/handler.gleam"
        self.write(src + "a/branch/sql/find.sql", "select 1 from a.t;\n")
        self.write(src + "a/branch/sql.gleam", "pub fn read() -> Int { 1 }\n")
        self.write(src + "a/review_probe.gleam", "import a/branch/sql\npub fn read() -> Int { sql.read() }\n")
        for dependency, messages in (
            ("sql", ("handler.gleam must not depend on a/branch/sql", "slice one must not import slice branch")),
            ("review_probe", ("handler.gleam must not depend on a/review_probe: reaches persistence in slice branch",)),
        ):
            with self.subTest(dependency=dependency):
                module = "a/branch/sql" if dependency == "sql" else "a/review_probe"
                self.write(handler, f"import {module}\npub fn run() -> Int {{ {dependency}.read() }}\n")
                self.assertEqual(Checker(self.root).run(), [f"{handler}:1: {message}" for message in messages])

    def test_shared_query_does_not_make_the_sibling_adapter_shared(self):
        src = "packages/a/src/"
        self.write(src + "a/sql/read.sql", "select 1 from a.t;\n")
        self.write(src + "a/sql.gleam", "pub fn read() -> Int { 1 }\n")
        self.write(src + "a/two/postgres.gleam", "import a/sql\npub fn read() -> Int { sql.read() }\n")
        self.write(src + "a/two/handler.gleam", "import a/two/postgres\npub fn run() -> Int { postgres.read() }\n")
        self.write("packages/a/test/a/two_test.gleam", "pub fn works_test() -> Nil { Nil }\n")
        self.write(src + "a/wrapper.gleam", "import a/two/postgres\npub fn read() -> Int { postgres.read() }\n")
        handler = src + "a/one/handler.gleam"
        self.write(handler, "import a/wrapper\npub fn run() -> Int { wrapper.read() }\n")
        self.assertEqual(Checker(self.root).run(), [
            f"{handler}:1: handler.gleam must not depend on a/wrapper: reaches persistence in slice two",
        ])

    def test_declared_shared_sql_is_only_shared_through_the_graph(self):
        src = "packages/a/src/"
        self.write("scripts/code_rules.toml",
                   RULES.read_text().replace('shared_sql = [', 'shared_sql = ["a/store/sql",', 1))
        for directory in ("store", "branch"):
            self.write(f"{src}a/{directory}/sql/read.sql", "select 1 from a.t;\n")
        self.write(src + "a/branch/sql.gleam", "pub fn read() -> Int { 1 }\n")
        self.write(src + "a/store/sql.gleam", "pub fn read() -> Int { 1 }\n")
        self.write(src + "a/store/adapter.gleam", """import a/store/sql
import pog

pub fn read(_db: pog.Connection) -> Int { sql.read() }
""")
        self.write(src + "a/facade.gleam", """import a/store/adapter
import pog

pub fn read(db: pog.Connection) -> Int { adapter.read(db) }
""")
        handler = src + "a/one/handler.gleam"
        self.write(handler, """import a/facade
import pog.{type Connection} as _

pub fn run(db: Connection) -> Int { facade.read(db) }
""")
        self.assertEqual(Checker(self.root).run(), [])

        domain = src + "a/domain.gleam"
        self.write(domain, "import a/facade\npub const read = facade.read\n")
        self.assertEqual(Checker(self.root).run(), [
            f"{domain}:1: domain.gleam must not depend on a/facade",
        ])
        self.write(domain, GOOD[domain])
        self.write(handler, "import a/store/sql\npub const run = sql.read\n")
        self.assertEqual(Checker(self.root).run(), [
            f"{handler}:1: handler.gleam must not depend on a/store/sql",
            f"{handler}:1: slice one must not import slice store",
        ])
        self.write(handler, """import a/facade
import pog.{type Connection} as _

pub fn run(db: Connection) -> Int { facade.read(db) }
""")
        adapter = src + "a/store/adapter.gleam"
        type_only = (self.root / adapter).read_text()
        self.write(adapter, """import a/store/sql
import pog

pub fn read(db: pog.Connection) -> Int {
  case pog.transaction(db, fn(_tx) { Ok(sql.read()) }) {
    Ok(value) -> value
    Error(_) -> 0
  }
}
""")
        self.assertEqual(Checker(self.root).run(), [
            f"{handler}:1: handler.gleam must not depend on a/facade: reaches persistence in slice store",
        ])
        self.write(adapter, type_only)
        self.write(src + "a/store/sql.gleam",
                   "import a/branch/sql as branch\npub const read = branch.read\n")
        self.assertEqual(Checker(self.root).run(), [
            f"{src}a/store/sql.gleam:1: slice store must not import slice branch",
            f"{handler}:1: handler.gleam must not depend on a/facade: reaches persistence in slice branch",
        ])

    def test_type_import_alias_is_not_a_record_receiver(self):
        src = "packages/a/src/"
        self.write(src + "a_types.gleam", """import a/one/sql

pub type Db { Db }
pub fn number() -> Int { sql.number() }
pub const fallback = 3
""")
        self.write(src + "a/one/sql.gleam", "pub fn number() -> Int { 3 }\n")
        domain = src + "a/domain.gleam"
        self.write(domain, "import a/shared\npub type Db = shared.DbAlias\npub const project = shared.project\n"
                           "pub const touched = shared.extra\n")
        header = """import a_types.{type Db} as entry

pub type Card { Card(number: Int) }
pub type LocalCard = Card
pub type AliasCard = LocalCard
pub type DbAlias = Db
pub fn project(entry: Card, _db: Db) -> Int { entry.number }
"""
        for label, extra, runtime in (
            ("parameter", "pub const extra = project\n", False),
            ("record alias", "pub fn extra(entry: AliasCard) -> Int { entry.number }\n", False),
            ("record alias missing a field", "pub fn extra(entry: AliasCard) -> Int { entry.number + entry.fallback }\n", True),
            ("let", "pub fn extra(card: Card) -> Int { let entry = card entry.number }\n", False),
            ("use", """fn with_card(next: fn(Card) -> Int) -> Int { next(Card(1)) }
pub fn extra() -> Int { use entry: Card <- with_card() entry.number }
""", False),
            ("case", "pub fn extra(card: Card) -> Int { case card { entry -> entry.number } }\n", False),
            ("separate function", "pub fn extra() -> Int { entry.number() }\n", True),
            ("binding initializer", """pub fn extra() -> Int {
  let entry = Card(entry.number())
  entry.number
}
""", True),
            ("separate arm", """pub fn extra(card: Card, flag: Bool) -> Int {
  case card, flag {
    entry, True -> entry.number
    _, False -> entry.number()
  }
}
""", True),
            ("constructor with local receiver", """pub fn extra(entry: Card) -> #(Int, Db) {
  #(entry.number, entry.Db)
}
""", True),
            ("runtime value with local receiver", """pub fn extra(entry: Card) -> Int {
  entry.number + entry.fallback
}
""", True),
        ):
            with self.subTest(label=label):
                self.write(src + "a/shared.gleam", header + extra)
                expected = [f"{domain}:1: domain.gleam must not depend on a/shared"] if runtime else []
                self.assertEqual(Checker(self.root).run(), expected)

    def test_each_violation_is_red(self):
        for title, name, text, expected in BROKEN:
            with self.subTest(title):
                self.write(name, text)
                found = Checker(self.root).run()
                self.assertTrue(
                    any(
                        expected in line and (line.startswith(f"{name}:") or line.endswith(f" {name}"))
                        for line in found
                    ),
                    found,
                )
                if name in GOOD:
                    self.write(name, GOOD[name])
                else:
                    (self.root / name).unlink()

    def test_the_web_interface_may_hold_typescript_and_vue(self):
        for name in ("app/pages/index.vue", "nuxt.config.ts", "eslint.config.mjs"):
            self.write(f"kumonren-ui/{name}", "export default {}\n")
        for directory in ("node_modules", ".nuxt", ".output", ".data", "test-results", "playwright-report"):
            self.write(f"kumonren-ui/{directory}/x/dependency.js", "")
            self.write(f"kumonren-ui/{directory}/x/README.md", "not ours")
        self.assertEqual(Checker(self.root).run(), [])

    def test_the_web_interface_holds_no_other_code(self):
        for name, expected in (
            ("kumonren-ui/a.gleam", "Gleam code lives in"),
            ("kumonren-ui/a/sql/find.sql", "SQL lives in"),
            ("kumonren-ui/a.ex", "our code is Gleam"),
            ("kumonren-ui/a.js", "our code is Gleam"),
            ("kumonren-ui/app/other.mjs", "our code is Gleam"),
            ("kumonren-ui.ts", "our code is Gleam"),
            ("web/a.ts", "our code is Gleam"),
            ("web/a.vue", "our code is Gleam"),
            ("web/kumonren-ui/a.ts", "our code is Gleam"),
            ("packages/a/src/a/a.ts", "our code is Gleam"),
            ("web/node_modules/x.js", "our code is Gleam"),
        ):
            with self.subTest(name):
                self.write(name, "")
                found = Checker(self.root).run()
                self.assertTrue(any(line.startswith(name) and expected in line for line in found), found)
                (self.root / name).unlink()

    def test_only_a_listed_file_may_be_longer(self):
        long = "// line\n" * 500
        self.write("packages/sessions/src/sessions.gleam", long)
        self.write("packages/sessions/gleam.toml", 'name = "sessions"\n[dependencies]\n')
        self.assertFalse(any("longer than" in line for line in Checker(self.root).run()))
        self.write("packages/a/src/a/x.gleam", long)
        self.assertIn("longer than 400", " ".join(Checker(self.root).run()))

    def test_only_the_listed_vendored_copy_is_accepted(self):
        hub, patched = "apps/hub/gleam.toml", 'pgo = { path = "../../vendor/pgo" }'
        dependency = 'name = "hub"\n[dependencies]\n{}\n'
        self.write(hub, dependency.format(patched))
        self.write("vendor/pgo/gleam.toml", 'name = "pgo"\n')
        self.write("vendor/pgo/src/pgo_pool.erl", "")
        self.write("vendor/pgo/README.md", "patched")
        self.assertEqual(Checker(self.root).run(), [])

        for other in (
            'pgo = { path = "../../vendor/other" }',
            'other = { path = "../../vendor/pgo" }',
            'other = { path = "../../vendor/other" }',
            'pgo = { path = "../../vendor/pgo", git = "https://x" }',
        ):
            with self.subTest(other):
                self.write(hub, dependency.format(other))
                found = Checker(self.root).run()
                self.assertTrue(any(line.startswith(hub) and "from Hex" in line for line in found), found)
        self.write(hub, dependency.format(patched))

        copy = "vendor/pgo/gleam.toml"
        for table, added in (
            ("dependencies", 'x = { path = "../../packages/a" }'),
            ("dependencies", 'x = { git = "https://x", ref = "1" }'),
            ("dev_dependencies", 'x = { path = "../other" }'),
        ):
            with self.subTest(added):
                self.write(copy, f'name = "pgo"\n[{table}]\n{added}\n')
                found = Checker(self.root).run()
                self.assertEqual(found, [f"{copy}:1: x: take it from Hex"])
        self.write(copy, 'name = "pgo"\n[dependencies]\nbackoff = "1"\n')
        self.assertEqual(Checker(self.root).run(), [])

        for name in ("vendor/pgo/src/extra.erl", "vendor/other/src/x.erl", "vendor/other/gleam.toml"):
            with self.subTest(name):
                self.write(name, "")
                found = Checker(self.root).run()
                self.assertTrue(any(line.startswith(name + ":") for line in found), found)
                (self.root / name).unlink()

    def test_allowed_sql_is_green(self):
        for sql in GOOD_SQL:
            with self.subTest(sql):
                self.assertEqual(list(violations(sql, "a", {"b"})), [])

    def test_foreign_or_unclear_sql_is_red(self):
        for sql in BAD_SQL:
            with self.subTest(sql):
                self.assertTrue(list(violations(sql, "a", {"b"})))


if __name__ == "__main__":
    unittest.main()
