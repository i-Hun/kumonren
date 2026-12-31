#!/usr/bin/env python3
"""Rules of docs/CODE.md that the Gleam compiler does not enforce.

Usage: check_code.py [ROOT]. Prints one line per violation, exits 1 if any.
Standard library only. Limits live in scripts/code_rules.toml.
"""

from __future__ import annotations

import re
import sys
import tomllib
from pathlib import Path
from typing import NamedTuple

from gleam_rules import CLOSE, OPEN, TOKEN, catch_alls, constructors, resolver, split, unannotated, unqualified, vague_errors
from sql_tables import violations

# Prototypes are not part of the shipped projects.
PROTOTYPES = "prototypes"
# All that a Gleam project may hold, and code that no other place may hold.
PROJECT_FILES = {".gleam", ".sql", ".toml", ".md"}
FOREIGN = {
    ".erl", ".hrl", ".ex", ".exs", ".lfe", ".xrl", ".yrl", ".core", ".c", ".rs", ".go",
    ".js", ".mjs", ".cjs", ".jsx", ".ts", ".tsx", ".vue",
}
# The web interface is the one place for TypeScript and Vue.
UI = "kumonren-ui"
UI_CODE = {".ts", ".vue"}
# The one file of its setup that is JavaScript.
UI_FILES = {f"{UI}/eslint.config.mjs"}
# Installed or generated there.
UI_OUTPUT = {"node_modules", ".nuxt", ".output", ".data", "test-results", "playwright-report"}
IMPORT = re.compile(
    r"\bimport\s+([a-z0-9_]+(?:\s*/\s*[a-z0-9_]+)*)"
    r"(?:\s*\.\s*\{([^}]*)\})?(?:\s*as\s+([a-z0-9_]+))?"
)
CRASH = re.compile(r"\blet\s+assert\b|\bassert\b|\bpanic\b|\btodo\b")
# Debug output. The compiler lets it through.
ECHO = re.compile(r"\becho\b")
CONNECTION_ONLY = re.compile(r"\s*type\s+Connection\s*,?\s*")


def strip(source: str) -> str:
    """Blanks strings and drops comments of Gleam code, keeping line numbers."""
    pattern = re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*', re.S)
    def blank(match: re.Match) -> str:
        # A comment must not look like a string: it would be part of a pattern.
        return '""' + "\n" * match[0].count("\n") if match[0][0] == '"' else ""

    return pattern.sub(blank, source)


class Import(NamedTuple):
    line: int
    module: str
    items: str
    alias: str | None


def imports(code: str):
    """Read imports from stripped code; Gleam allows them on the same line."""
    for match in IMPORT.finditer(code):
        module, items, alias = match.groups()
        module = "/".join(part.strip() for part in module.split("/"))
        yield Import(code.count("\n", 0, match.start()) + 1, module, items or "", alias)


def imports_values(items: str) -> bool:
    names = (item.split() for item in items.split(","))
    return any(words[0] != "type" for words in names if words)


VALUE_TOKEN = re.compile(r"[!=]=|[<>]=\.?|[<>+\-*/]\.|&&|" + TOKEN.pattern)
INFIX = set("|| && == != < <= > >= <. <=. >. >=. <> |> + - * / % +. -. *. /.".split())


def value_qualifiers(code: str) -> set[str]:
    """Keep a value edge unless the receiver is known to have that field.

    A local name alone is insufficient: Gleam can fall back to module access
    when the record has no such field. Only simple, proven record bindings
    suppress an edge; this scan does not infer types.
    """
    tokens = VALUE_TOKEN.findall(IMPORT.sub(" ", code)) + [""] * 4
    stack, groups = [], {}
    for i, token in enumerate(tokens):
        if token in OPEN:
            stack.append(i)
        elif token in CLOSE and stack:
            groups[stack.pop()] = i + 1

    def type_end(i: int) -> int:
        while tokens[i] == "fn" and i + 1 in groups and tokens[groups[i + 1]] == "->":
            i = groups[i + 1] + 1
        if tokens[i] == "#(":
            return groups.get(i, i + 1)
        after = i + (3 if tokens[i + 1] == "." else 1)
        return groups.get(after, after) if tokens[after] == "(" else after

    def signature(i: int) -> tuple[int, int]:
        args = i + (1 if tokens[i + 1] == "(" else 2)
        after = groups.get(args, args)
        return args, type_end(after + 1) if tokens[after] == "->" else after

    def until(i: int, stops: tuple[str, ...]) -> int:
        while tokens[i] and tokens[i] not in stops and tokens[i] not in CLOSE:
            i = groups.get(i, i + 1)
        return i

    records, aliases, type_declarations = {}, {}, {}
    for i, token in enumerate(tokens):
        if token != "type":
            continue
        body = groups.get(i + 2, i + 2) if tokens[i + 2] == "(" else i + 2
        type_declarations[i] = type_end(body + 1) if tokens[body] == "=" else groups.get(body, body)
        if tokens[body] == "=" and type_declarations[i] == body + 2:
            aliases[tokens[i + 1]] = tokens[body + 1]
        # A single constructor with named fields needs no variant inference.
        args = body + 2
        if tokens[body] == "{" and tokens[args] == "(" and groups.get(args) == groups[body] - 1:
            records[tokens[i + 1]] = {
                part[0] for part in split(tokens[args + 1 : groups[args] - 1], ",")
                if len(part) > 1 and part[1] == ":"
            }

    def case_body(i: int) -> int:
        while True:
            i = expression_end(i)
            if tokens[i] != ",":
                return i
            i += 1

    def expression_end(i: int) -> int:
        """Find the end of one expression without interpreting operators."""
        while tokens[i] and tokens[i] not in CLOSE:
            while tokens[i] in ("!", "-"):
                i += 1
            if tokens[i] == "fn":
                _, body = signature(i)
                i = groups.get(body, body)
            elif tokens[i] == "case":
                body = case_body(i + 1)
                i = groups.get(body, body)
            elif tokens[i] in ("panic", "todo") and tokens[i + 1] == "as":
                return expression_end(i + 2)
            else:
                i = groups.get(i, i + 1)
            while tokens[i] == "." or (tokens[i] == "(" and i in groups):
                i = i + 2 if tokens[i] == "." else groups[i]
            if tokens[i] not in INFIX:
                break
            i += 1
        return i

    def typed_binding(part: list[str], *, parameter: bool = False) -> tuple[str, set[str]]:
        names, *annotation = split(part, ":")
        name = names[-1] if names and (parameter or len(names) == 1) else ""
        kind = annotation[0] if annotation else []
        type_name = kind[0] if kind and kind[1:2] != ["."] else ""
        seen = set()
        while type_name in aliases and type_name not in seen:
            seen.add(type_name)
            type_name = aliases[type_name]
        fields = records.get(type_name)
        return name, fields or set()

    qualifiers = set()

    def walk(i: int, end: int, bound: dict[str, set[str]]) -> None:
        while i < end:
            token = tokens[i]
            if i in type_declarations:
                i = type_declarations[i]
                continue
            if token == "fn":
                args, body = signature(i)
                if args in groups and tokens[args] == "(":
                    if tokens[body] == "{" and body in groups:
                        params = split(tokens[args + 1 : groups[args] - 1], ",")
                        walk(body + 1, groups[body] - 1,
                             bound | dict(typed_binding(part, parameter=True) for part in params))
                        body = groups[body]
                    i = body
                    continue
            if token in ("let", "use", "const"):
                start = i + 1
                if tokens[start] == "assert":
                    start += 1
                assign = until(start, ("=", "<-"))
                if tokens[assign] in ("=", "<-"):
                    value = assign + 1
                    if token == "const":
                        i = value
                        continue
                    stop = expression_end(value)
                    walk(value, stop, bound)
                    # Clear previous proofs for names that may be rebound by a
                    # pattern. Restore only simple names with an explicit type
                    # or a plain local variable as their initializer.
                    bound = bound.copy()
                    for part in split(tokens[start:assign], ","):
                        name, fields = typed_binding(part)
                        if not fields and token == "let" and stop == value + 1:
                            fields = bound.get(tokens[value], set())
                        for word in part:
                            bound.pop(word, None)
                        if name and fields:
                            bound[name] = fields
                    i = stop
                    continue
                bound = {}
            if token == "case":
                body = case_body(i + 1)
                if tokens[body] == "{" and body in groups:
                    walk(i + 1, body, bound)
                    subjects = split(tokens[i + 1 : body], ",")
                    arm, close = body + 1, groups[body] - 1
                    while arm < close:
                        arrow = until(arm, ("->",))
                        if tokens[arrow] != "->":
                            walk(arm, close, {})
                            break
                        guard = until(arm, ("if", "->"))
                        pattern = tokens[arm:guard]
                        walk(arm, guard, {})
                        local = {name: fields for name, fields in bound.items() if name not in pattern}
                        if "|" not in pattern:
                            for part, subject in zip(split(pattern, ","), subjects):
                                if len(part) == len(subject) == 1 and subject[0] in bound:
                                    local[part[0]] = bound[subject[0]]
                        walk(guard, arrow, local)
                        stop = expression_end(arrow + 1)
                        walk(arrow + 1, stop, local)
                        arm = stop
                    i = close + 1
                    continue
                bound = {}
            if i in groups:
                walk(i + 1, groups[i] - 1, bound)
                i = groups[i]
                continue
            if tokens[i + 1] == "." and tokens[i - 1] != "." and tokens[i + 2] not in bound.get(token, ()):
                qualifiers.add(token)
            i += 1

    walk(0, len(tokens) - 4, {})
    return qualifiers


def value_imports(code: str, declarations: list[Import]):
    qualifiers = None
    for item in declarations:
        if imports_values(item.items) or (not item.items.strip() and item.alias != "_"):
            yield item
        elif item.alias != "_":
            if qualifiers is None:
                qualifiers = value_qualifiers(code)
            if (item.alias or item.module.rsplit("/", 1)[-1]) in qualifiers:
                yield item


def slice_of(project: str, module: str) -> str | None:
    """Only modules below <project>/<slice>/ belong to a slice."""
    parts = module.split("/", 2)
    return parts[1] if len(parts) == 3 and parts[0] == project else None


def reach(importers: dict[str, list[str]], seeds: set[str]) -> set[str]:
    reached, pending = set(), list(seeds)
    while pending:
        if (module := pending.pop()) not in reached:
            reached.add(module)
            pending.extend(importers[module])
    return reached


class Checker:
    def __init__(self, root: Path):
        self.root = root
        self.rules = tomllib.loads((root / "scripts/code_rules.toml").read_text())
        self.problems: list[str] = []
        self.packages = {
            toml.parent.name: toml.parent for toml in sorted(root.glob("packages/*/gleam.toml"))
        }
        self.apps = {toml.parent.name: toml.parent for toml in sorted(root.glob("apps/*/gleam.toml"))}

    def report(self, path: Path, line: int, text: str) -> None:
        self.problems.append(f"{path.relative_to(self.root)}:{line}: {text}")

    def files(self) -> list[Path]:
        found = []
        for path in sorted(self.root.rglob("*")):
            parts = path.relative_to(self.root).parts
            output = parts[0] in ("apps", "packages") and parts[2:3] == ("build",)
            output = output or (parts[0] == UI and len(parts) > 2 and parts[1] in UI_OUTPUT)
            if path.is_file() and parts[0] not in (".git", PROTOTYPES) and not output:
                found.append(path)
        return found

    def run(self) -> list[str]:
        projects = {**self.packages, **self.apps}
        homes = {home: name for name, home in projects.items()}
        # What `gleam_rules` calls our types: our modules and their constructors.
        self.declared = {
            path.relative_to(home / part).with_suffix("").as_posix(): constructors(
                strip(path.read_text())
            )
            for home in projects.values()
            for part in ("src", "test", "dev")
            for path in (home / part).rglob("*.gleam")
        }
        sources: dict[Path, dict[str, dict[Import, bool]]] = {home: {} for home in homes}
        for path in self.files():
            relative = path.relative_to(self.root)
            home = self.root.joinpath(*relative.parts[:2])
            self.placement(path, relative, homes.get(home))
            if path.suffix == ".gleam" and home in homes:
                if relative.parts[2] == "src":
                    module = Path(*relative.parts[3:]).with_suffix("").as_posix()
                    sources[home][module] = self.source(homes[home], home, path)
                else:
                    self.test_source(homes[home], home, path)
            if path.suffix == ".sql" and home in homes:
                self.tables(path, homes[home])
        for name, home in projects.items():
            self.postgres_boundaries(name, home / "src", sources[home])
            self.dependencies(name, home)
            self.slices(name, home)
        for path in self.rules["vendored"].values():
            self.vendored_dependencies(self.root / path.removeprefix("../../") / "gleam.toml")
        for path in sorted((self.root / "migrations").glob("*.sql")):
            match = re.fullmatch(r"\d{4}_([a-z_]+?)(?:__[a-z0-9_]+)?\.sql", path.name)
            if not match or match[1] not in self.packages:
                self.report(path, 1, "name it NNNN_<package>.sql or NNNN_<package>__<what>.sql")
            else:
                self.tables(path, match[1])
        self.bridges()
        self.documentation()
        return self.problems

    def postgres_boundaries(self, name: str, src: Path, sources: dict[str, dict[Import, bool]]) -> None:
        importers: dict[str, list[str]] = {module: [] for module in sources}
        sql = {module for module in sources if module.rsplit("/", 1)[-1] == "sql"}
        drivers = set()
        for module, dependencies in sources.items():
            for item in dependencies:
                if item.module in sources:
                    importers[item.module].append(module)
                elif item.module == "pog":
                    drivers.add(module)
        seeds = sql | drivers
        postgres = reach(importers, seeds)
        shared_sql = sql.intersection(self.rules.get("postgres", {}).get("shared_sql", ()))
        through_shared = reach(importers, shared_sql)
        handlers = {m: m.split("/")[1] for m in sources if re.fullmatch(rf"{name}/[^/]+/handler", m)}
        private_seeds: dict[str, set[str]] = {}
        for module in seeds - shared_sql:
            owner = slice_of(name, module)
            if owner is None:
                continue
            if module not in sql and module in through_shared:
                # A wrapper of shared SQL may name pog solely in its types.
                pog = next(item for item in sources[module] if item.module == "pog")
                if not imports_values(pog.items) and (pog.alias or "pog") not in value_qualifiers(
                    strip((src / f"{module}.gleam").read_text())
                ):
                    continue
            private_seeds.setdefault(owner, set()).add(module)
        marked = set(handlers.values())
        for module in postgres - shared_sql:
            owner = slice_of(name, module)
            if owner in marked:
                # A marked slice owns its adapters even when they call shared SQL.
                private_seeds.setdefault(owner, set()).add(module)
        private = {owner: reach(importers, private_seeds[owner]) for owner in sorted(private_seeds)}
        for module in sources:
            owner = handlers.get(module)
            if owner is None and module.rsplit("/", 1)[-1] != "domain":
                continue
            path = src / f"{module}.gleam"
            for item, allowed in sources[module].items():
                if not allowed:  # The direct rules already reported it.
                    continue
                message = f"{path.name} must not depend on {item.module}"
                if owner is None and item.module in postgres:
                    self.report(path, item.line, message)
                if owner is not None:
                    for sibling, reachable in private.items():
                        if sibling != owner and item.module in reachable:
                            self.report(path, item.line, f"{message}: reaches persistence in slice {sibling}")

    def bridges(self) -> None:
        files = sorted((self.root / self.rules["ffi"]["package"] / "src").rglob("*.ex"))
        limit = self.rules["ffi"]["max_elixir_lines"]
        lines = sum(path.read_text().count("\n") for path in files)
        if lines > limit:
            self.report(files[0], 1, f"{lines} lines of Elixir in all bridges, the limit is {limit}")

    def placement(self, path: Path, relative: Path, project: str | None) -> None:
        """Code outside the known projects would be seen by no other rule."""
        kind, where = path.suffix.lower(), relative.parts
        if str(relative) in self.rules["foreign_code"]:
            return
        if where[0] in ("apps", "packages"):
            bridge = kind == ".ex" and relative.is_relative_to(self.rules["ffi"]["package"] + "/src")
            if kind not in PROJECT_FILES and path.name != ".gitignore" and not bridge:
                self.report(path, 1, "our code is Gleam, a bridge in Elixir belongs to the ffi package")
        elif kind in FOREIGN and not (
            where[0] == UI and (kind in UI_CODE or str(relative) in UI_FILES)
        ):
            self.report(path, 1, "our code is Gleam and lives in apps/ and packages/")
        if kind == ".gleam" and not (project and where[2] in ("src", "test", "dev")):
            self.report(path, 1, "Gleam code lives in a package or an application")
        if path.name == "gleam.toml" and not (project and len(where) == 3):
            self.report(path, 1, "a project is apps/<name> or packages/<name>")
        if kind == ".sql" and not (project and path.parent.name == "sql"):
            if where[:-1] != ("migrations",):
                self.report(path, 1, "SQL lives in migrations/ or in sql/ of a slice")
        if path.name == "sql.gleam" and not list((path.parent / "sql").glob("*.sql")):
            self.report(path, 1, "sql.gleam is generated by squirrel from sql/, which is missing")

    def dependencies(self, name: str, home: Path) -> None:
        toml = home / "gleam.toml"
        config = tomllib.loads(toml.read_text())
        if config.get("name") != name:
            self.report(toml, 1, f"package name must be {name}")
        for table in ("dependencies", "dev_dependencies"):
            for dependency, source in config.get(table, {}).items():
                # Any Hex package is fine: manifest.toml pins its version and checksum.
                local = isinstance(source, dict)
                patched = {"path": self.rules["vendored"].get(dependency)}
                if local and source != patched and (dependency not in self.packages or set(source) != {"path"}):
                    self.report(toml, 1, f"{dependency}: take it from Hex or from packages/*")

    def vendored_dependencies(self, toml: Path) -> None:
        """A patched copy takes everything from Hex."""
        if not toml.exists():
            return
        config = tomllib.loads(toml.read_text())
        for table in ("dependencies", "dev_dependencies"):
            for dependency, source in config.get(table, {}).items():
                if isinstance(source, dict):
                    self.report(toml, 1, f"{dependency}: take it from Hex")

    def source(self, name: str, home: Path, path: Path) -> dict[Import, bool]:
        raw = path.read_text()
        code = strip(raw)
        inside = path.relative_to(home / "src")
        generated = path.name == "sql.gleam"
        line_of = lambda match: code.count("\n", 0, match.start()) + 1

        long = self.rules.get("long_files", {})
        limit = long.get(path.relative_to(self.root).as_posix(), self.rules["max_lines"])
        if not generated and raw.count("\n") > limit:
            self.report(path, 1, f"longer than {limit} lines")
        if home != self.root / self.rules["ffi"]["package"]:
            for match in re.finditer(r"@external\b", code):
                self.report(path, line_of(match), "@external belongs to the ffi package")
        entry = name in self.apps and inside == Path(f"{name}.gleam")
        for match in CRASH.finditer(code):
            if not (entry and match.group() == "panic"):
                self.report(path, line_of(match), f"no `{match.group()}` in src, return a Result")
        for match in ECHO.finditer(code):
            self.report(path, line_of(match), "no `echo` in src, it is debug output")
        if not generated:
            self.conventions(path, code, inside.with_suffix("").as_posix())
            for match in re.finditer(r"\bpog\s*\.\s*query\b", code):
                self.report(path, line_of(match), "write SQL in a .sql file and run squirrel")

        slice_name = inside.parts[1] if len(inside.parts) > 2 else None
        slice_handler = slice_name is not None and inside == Path(name, slice_name, "handler.gleam")
        declarations, blocked = list(imports(code)), set()
        for item in declarations:
            line, module, items, alias = item
            connection_only = False
            owner, _, rest = module.partition("/")
            if module == "pog":
                has_values = imports_values(items)
                types_only = alias == "_" and bool(items.strip()) and not has_values
                connection_only = slice_handler and types_only and CONNECTION_ONLY.fullmatch(items) is not None
                # An alias or unqualified function would hide calls to query.
                if not generated and not types_only and (alias or has_values):
                    self.report(path, line, "import pog under its own name, only types without it")
            self.foreign_import(name, path, line, module)
            if module == "envoy" and inside != Path(name) / "config.gleam":
                self.report(path, line, "only config.gleam of an application reads the environment")
            if path.name in ("domain.gleam", "ports.gleam", "handler.gleam"):
                pure = owner == name or (owner == "gleam" and not rest.startswith(("erlang", "otp", "http")))
                allowed = pure and not module.endswith(("/postgres", "/sql"))
                if path.name in ("domain.gleam", "ports.gleam") and module.endswith("/handler"):
                    allowed = False
                own_adapter = slice_handler and module == f"{name}/{slice_name}/postgres"
                if not (allowed or own_adapter or connection_only):
                    self.report(path, line, f"{path.name} must not depend on {module}")
                    blocked.add(item)
            other = slice_of(name, module)
            if slice_name and other and other != slice_name:
                self.report(path, line, f"slice {slice_name} must not import slice {other}")
                blocked.add(item)
        return {item: item not in blocked for item in value_imports(code, declarations)}

    def conventions(self, path: Path, code: str, module: str) -> None:
        """The Gleam conventions of `gleam_rules`."""
        for line, name in unqualified(code):
            self.report(path, line, f"`{name}` is imported without its module")
        for line, _ in unannotated(code):
            self.report(path, line, "an argument or the result of this function has no type")
        for line, name in vague_errors(code):
            self.report(path, line, f"the error of a `Result` is `{name}`, give it a type")
        for line in catch_alls(code, resolver(module, code, self.declared)):
            self.report(path, line, "`_` or a name stands for constructors of our types, list them")

    def foreign_import(self, name: str, path: Path, line: int, module: str) -> None:
        owner, _, rest = module.partition("/")
        if owner in self.packages and owner != name and rest:
            self.report(path, line, f"import {owner}, not its internal {module}")
        if owner in self.apps and owner != name:
            self.report(path, line, "a package must not import an application")

    def test_source(self, name: str, home: Path, path: Path) -> None:
        """Tests may crash, but they keep the borders and the conventions."""
        code = strip(path.read_text())
        inside = path.relative_to(home).parts
        self.conventions(path, code, Path(*inside[1:]).with_suffix("").as_posix())
        for line, module, _, _ in imports(code):
            self.foreign_import(name, path, line, module)
        for match in re.finditer(r"@external\b", code):
            self.report(path, code.count("\n", 0, match.start()) + 1, "@external belongs to the ffi package")

    def tables(self, path: Path, owner: str) -> None:
        others = (set(self.packages) | set(self.apps)) - {owner}
        for line, text in violations(path.read_text(), owner, others):
            self.report(path, line, text)

    def slices(self, name: str, home: Path) -> None:
        inner = home / "src" / name
        for handler in sorted(inner.glob("*/handler.gleam")):
            test = home / "test" / name / f"{handler.parent.name}_test.gleam"
            if not test.exists() or not re.search(r"^pub fn \w+_test\(", test.read_text(), re.M):
                self.report(handler, 1, f"slice without {test.relative_to(self.root)}")

    def documentation(self) -> None:
        """The first pattern that fits a document gives its limit."""
        limits = {}
        for pattern, limit in self.rules["documentation"].items():
            for path in self.root.glob(pattern):
                limits.setdefault(path, limit)
        for path in self.files():
            if path.suffix.lower() not in (".md", ".txt", ".rst", ".adoc"):
                continue
            words = len(path.read_text().split())
            if path not in limits:
                self.report(path, 1, "a new document needs a word limit in scripts/code_rules.toml")
            elif words > limits[path]:
                self.report(path, 1, f"{words} words, the limit is {limits[path]}")


def main() -> int:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).parent.parent).resolve()
    problems = Checker(root).run()
    print("\n".join(problems) or "code rules: ok")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
