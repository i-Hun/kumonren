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

SKIP = {".git", "build", "node_modules"}
# Evidence of finished milestones; deleted once the hub replaces it.
PROTOTYPES = "prototypes"
FOREIGN = {".erl", ".hrl", ".ex", ".exs", ".mjs", ".js", ".ts"}
IMPORT = re.compile(r"^import\s+([a-z0-9_/]+)", re.M)
CRASH = re.compile(r"\blet\s+assert\b|\bpanic\b|\btodo\b")
TABLE = re.compile(
    r"\b(?:from|join|into|update|table|references|schema)\s+(?:if\s+not\s+exists\s+)?"
    r"(?!set\b|skip\b|nowait\b)([a-z_]+)(?:\.([a-z_]+))?",
    re.I,
)


def strip(source: str) -> str:
    """Blanks strings and comments of Gleam code, keeping line numbers."""
    pattern = re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*', re.S)
    return pattern.sub(lambda m: '""' + "\n" * m.group().count("\n"), source)


def strip_sql(source: str) -> str:
    return re.sub(r"--[^\n]*|'(?:[^']|'')*'", " ", source)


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
            if path.is_file() and not SKIP & set(parts) and parts[0] != PROTOTYPES:
                found.append(path)
        return found

    def run(self) -> list[str]:
        for path in self.files():
            relative = path.relative_to(self.root)
            if path.suffix in FOREIGN and relative.parts[0] in ("apps", "packages"):
                if str(relative) not in self.rules["foreign_code"]:
                    self.report(path, 1, "only Gleam is allowed here")
        for name, home in {**self.packages, **self.apps}.items():
            self.dependencies(name, home)
            for path in sorted((home / "src").rglob("*.gleam")):
                self.source(name, home, path)
            for path in sorted((home / "src").rglob("*.sql")):
                self.tables(path, name)
            self.slices(name, home)
        for path in sorted((self.root / "migrations").glob("*.sql")):
            match = re.fullmatch(r"\d{4}_([a-z_]+?)(?:__[a-z0-9_]+)?\.sql", path.name)
            if not match or match[1] not in self.packages:
                self.report(path, 1, "name it NNNN_<package>.sql or NNNN_<package>__<what>.sql")
            else:
                self.tables(path, match[1])
        self.documentation()
        return self.problems

    def dependencies(self, name: str, home: Path) -> None:
        toml = home / "gleam.toml"
        config = tomllib.loads(toml.read_text())
        if config.get("name") != name:
            self.report(toml, 1, f"package name must be {name}")
        for table in ("dependencies", "dev_dependencies"):
            for dependency, source in config.get(table, {}).items():
                local = isinstance(source, dict)
                if local and (dependency not in self.packages or set(source) != {"path"}):
                    self.report(toml, 1, f"{dependency}: only packages/* may be a path dependency")
                if not local and dependency not in self.rules["dependencies"]["allowed"]:
                    self.report(toml, 1, f"{dependency} is not an allowed dependency")

    def source(self, name: str, home: Path, path: Path) -> None:
        raw = path.read_text()
        code = strip(raw)
        inside = path.relative_to(home / "src")
        generated = path.name == "sql.gleam"
        line_of = lambda match: code.count("\n", 0, match.start()) + 1

        if not generated and raw.count("\n") > self.rules["max_lines"]:
            self.report(path, 1, f"longer than {self.rules['max_lines']} lines")
        if home != self.root / self.rules["ffi"]["package"]:
            for match in re.finditer(r"@external\b", code):
                self.report(path, line_of(match), "@external belongs to the ffi package")
        entry = name in self.apps and inside == Path(f"{name}.gleam")
        for match in CRASH.finditer(code):
            if not (entry and match.group() == "panic"):
                self.report(path, line_of(match), f"no `{match.group()}` in src, return a Result")
        if not generated:
            for match in re.finditer(r"\bpog\.query\b", code):
                self.report(path, line_of(match), "write SQL in a .sql file and run squirrel")

        slice_name = inside.parts[1] if len(inside.parts) > 2 else None
        for match in IMPORT.finditer(code):
            module, line = match[1], line_of(match)
            owner, _, rest = module.partition("/")
            if owner in self.packages and owner != name and rest:
                self.report(path, line, f"import {owner}, not its internal {module}")
            if owner in self.apps and owner != name:
                self.report(path, line, "a package must not import an application")
            if module == "envoy" and inside != Path(name) / "config.gleam":
                self.report(path, line, "only config.gleam of an application reads the environment")
            if path.name in ("domain.gleam", "ports.gleam", "handler.gleam"):
                pure = owner == name or (owner == "gleam" and not rest.startswith(("erlang", "otp", "http")))
                if not pure or module.endswith(("/postgres", "/sql")):
                    self.report(path, line, f"{path.name} must not depend on {module}")
            if slice_name and owner == name:
                other = rest.split("/")
                if len(other) > 1 and other[0] != slice_name:
                    self.report(path, line, f"slice {slice_name} must not import slice {other[0]}")

    def tables(self, path: Path, owner: str) -> None:
        code = strip_sql(path.read_text())
        local = {name.lower() for name in re.findall(r"\b([a-z_]+)\s+as\s*(?:not\s+materialized\s*|materialized\s*)?\(", code, re.I)}
        for match in TABLE.finditer(code):
            line = code.count("\n", 0, match.start()) + 1
            schema, table = match[1].lower(), match[2]
            if schema in local and not table:
                continue
            if match.group().lower().startswith("schema"):
                if schema != owner:
                    self.report(path, line, f"schema {schema} does not belong to {owner}")
            elif not table:
                self.report(path, line, f"write {owner}.{schema}, tables need their schema")
            elif schema != owner:
                self.report(path, line, f"table {schema}.{table} does not belong to {owner}")

    def slices(self, name: str, home: Path) -> None:
        inner = home / "src" / name
        for handler in sorted(inner.glob("*/handler.gleam")):
            test = home / "test" / name / f"{handler.parent.name}_test.gleam"
            if not test.exists():
                self.report(handler, 1, f"slice without {test.relative_to(self.root)}")

    def documentation(self) -> None:
        for pattern, limit in self.rules["documentation"].items():
            for path in sorted(self.root.glob(pattern)):
                words = len(path.read_text().split())
                if words > limit:
                    self.report(path, 1, f"{words} words, the limit is {limit}")


def main() -> int:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).parent.parent).resolve()
    problems = Checker(root).run()
    print("\n".join(problems) or "code rules: ok")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
