#!/usr/bin/env python3
"""Check every relative link and Markdown anchor in the repository.

One command:  python3 scripts/link_check.py
"""

from __future__ import annotations

import os
import re
import sys
from pathlib import Path
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parent.parent
SKIP_DIRS = frozenset({".git", "build", "node_modules", "target"})
LINK = re.compile(r"\[[^\]]*\]\(([^()]*)\)")
HEADING = re.compile(r"^#{1,6}\s+(.*\S)\s*$")
FENCE = re.compile(r"^(?:`{3,}|~{3,})")
INLINE_CODE = re.compile(r"`[^`]*`")
EXTERNAL = re.compile(r"^[A-Za-z][A-Za-z0-9+.-]*:")


def slug(heading: str) -> str:
    """GitHub heading anchor: lowercase, punctuation dropped, spaces to '-'."""
    text = heading.strip().lower()
    text = re.sub(r"[`*_]", "", text)
    text = re.sub(r"[^\w\s-]", "", text)
    return text.replace(" ", "-")


def markdown_lines(text: str) -> list[str]:
    """Lines outside fenced code blocks."""
    lines: list[str] = []
    fence = ""
    for line in text.splitlines():
        stripped = line.lstrip()
        if fence:
            if stripped.startswith(fence):
                fence = ""
            continue
        match = FENCE.match(stripped)
        if match:
            fence = stripped[:3]
            continue
        lines.append(line)
    return lines


def anchors(path: Path, cache: dict[Path, set[str]]) -> set[str]:
    if path not in cache:
        out: set[str] = set()
        seen: dict[str, int] = {}
        for line in markdown_lines(path.read_text(encoding="utf-8")):
            match = HEADING.match(line)
            if not match:
                continue
            base = slug(match.group(1))
            count = seen.get(base, 0)
            seen[base] = count + 1
            out.add(base if count == 0 else f"{base}-{count}")
        cache[path] = out
    return cache[path]


def markdown_files() -> list[Path]:
    found: list[Path] = []
    for dirpath, dirnames, filenames in os.walk(ROOT):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for name in filenames:
            if name.endswith(".md"):
                found.append(Path(dirpath) / name)
    return sorted(found, key=lambda p: str(p))


def target_of(raw: str) -> str:
    raw = raw.strip()
    if raw.startswith("<") and ">" in raw:
        return raw[1:raw.index(">")]
    return raw.split()[0] if raw.split() else ""


def relative_targets(text: str) -> list[str]:
    out: list[str] = []
    for match in LINK.finditer(text):
        target = target_of(match.group(1))
        if target and not target.startswith("#") and not EXTERNAL.match(target) and not target.startswith("/"):
            out.append(target)
    return out


def check_link(source: Path, target: str, cache: dict[Path, set[str]]) -> str | None:
    path_part, _, anchor = target.partition("#")
    path_part = unquote(path_part.partition("?")[0])
    destination = (source.parent / path_part).resolve() if path_part else source
    shown = str(source.relative_to(ROOT))
    if not destination.exists():
        return f"{shown}: {target} -> no such file or directory"
    anchor = unquote(anchor).lower()
    if anchor and destination.is_file() and destination.suffix == ".md":
        if anchor not in anchors(destination, cache):
            return f"{shown}: {target} -> no anchor '#{anchor}' in {path_part}"
    return None


def main() -> int:
    files = markdown_files()
    cache: dict[Path, set[str]] = {}
    errors: list[str] = []
    links = 0
    for source in files:
        text = "\n".join(INLINE_CODE.sub("", line) for line in markdown_lines(source.read_text(encoding="utf-8")))
        for target in relative_targets(text):
            links += 1
            problem = check_link(source, target, cache)
            if problem:
                errors.append(problem)

    if errors:
        for problem in errors:
            print(problem)
        return 1
    print(f"link_check: OK ({len(files)} файлов, {links} ссылок)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
