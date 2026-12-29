"""Four rules of the Gleam conventions that the compiler does not enforce.

https://gleam.run/documentation/conventions-patterns-and-anti-patterns/

Functions take code with strings and comments blanked, as `gleam format`
leaves it: a top-level item starts its line, and the clauses of a `case` share
one indentation. Tokens only, no grammar and no types: what a list pattern or
a guard names is not seen.
"""

from __future__ import annotations

import re
from collections.abc import Iterator

IMPORT = re.compile(
    r"^import\s+([a-z0-9_/]+)(?:\s*\.\s*\{([^}]*)\})?(?:\s+as\s+([a-z0-9_]+))?", re.M
)
FUNCTION = re.compile(r"^(?:pub\s+)?fn\s+([a-z0-9_]+)\s*\(", re.M)
TYPE = re.compile(r"^(?:pub\s+)?(?:opaque\s+)?type\s+\w+\s*(?:\([^)]*\))?\s*\{", re.M)
TOKEN = re.compile(r'""|#\(|->|<-|<<|>>|<>|\|>|\|\||\.\.|[A-Za-z_]\w*|\d[\w.]*|\S')
OPEN = {"(", "[", "{", "#(", "<<"}
CLOSE = {")", "]", "}", ">>"}
WILD = ("wild",)
OTHER = ("other",)


def unqualified(code: str) -> Iterator[tuple[int, str]]:
    """Functions and constants imported without their module."""
    for match in IMPORT.finditer(code):
        line = code.count("\n", 0, match.start()) + 1
        for item in (match[2] or "").split(","):
            words = item.split()
            if words and words[0] != "type" and not words[0][0].isupper():
                yield line, words[0]


def vague_errors(code: str) -> Iterator[tuple[int, str]]:
    """`Result` types whose error says nothing: `Nil` or `String`."""
    # An external function has the type of what the other language returns.
    code = re.sub(
        r"^@external\b.*?(?:\n\s*\n|\Z)",
        lambda match: "\n" * match[0].count("\n"),
        code,
        flags=re.M | re.S,
    )
    for match in re.finditer(r"\bResult\(", code):
        inside = code[match.end() : closing(code, match.end())]
        words = split(TOKEN.findall(inside), ",")
        words = [part for part in words if part]
        if len(words) == 2 and words[1] in (["Nil"], ["String"]):
            yield code.count("\n", 0, match.start()) + 1, words[1][0]


def closing(code: str, start: int) -> int:
    """The position of the bracket that closes the one before `start`."""
    depth = 1
    for match in re.finditer(r"[(\[{}\])]", code[start:]):
        depth += 1 if match[0] in OPEN else -1
        if depth == 0:
            return start + match.start()
    return len(code)


def split(tokens: list, separator: str) -> list[list]:
    """Splits tokens at a separator that is outside every bracket."""
    parts, depth = [[]], 0
    for token in tokens:
        depth += (token in OPEN) - (token in CLOSE)
        if depth == 0 and token == separator:
            parts.append([])
        else:
            parts[-1].append(token)
    return parts


def unannotated(code: str) -> Iterator[tuple[int, str]]:
    """Functions of a module without the type of an argument or of the result."""
    for match in FUNCTION.finditer(code):
        end = closing(code, match.end())
        parameters = split(TOKEN.findall(code[match.end() : end]), ",")
        typed = all(":" in parameter for parameter in parameters if parameter)
        if not typed or not code[end + 1 :].lstrip().startswith("->"):
            yield code.count("\n", 0, match.start()) + 1, match[1]


def constructors(code: str) -> set[str]:
    """Names of the constructors that a module declares."""
    found = set()
    for match in TYPE.finditer(code):
        depth = 0
        for token in TOKEN.findall(code[match.end() : closing(code, match.end())]):
            depth += (token in OPEN) - (token in CLOSE)
            if depth == 0 and token[0].isupper():
                found.add(token)
    return found


def clauses(code: str) -> Iterator[list[tuple[int, list[str]]]]:
    """For each `case`, the line and the pattern tokens of every clause."""
    tokens = []
    for number, line in enumerate(code.split("\n"), 1):
        for index, match in enumerate(TOKEN.finditer(line)):
            tokens.append((match[0], number, match.start(), index == 0))
    for start, token in enumerate(tokens):
        if token[0] != "case":
            continue
        brace = opening(tokens, start + 1)
        if brace is None or brace + 1 >= len(tokens):
            continue
        indent = tokens[brace + 1][2]
        found, depth, pattern = [], 0, None
        for text, number, column, first in tokens[brace + 1 :]:
            if depth == 0 and text == "}":
                break
            if pattern is None and depth == 0 and first and column == indent:
                if text not in ("|", "|>"):
                    pattern = (number, [])
            depth += (text in OPEN) - (text in CLOSE)
            if pattern is not None:
                if depth == 0 and text == "->":
                    found.append(pattern)
                    pattern = None
                else:
                    pattern[1].append(text)
        yield found


def opening(tokens: list, start: int) -> int | None:
    """The brace of the clauses: outside brackets, the last token of its line."""
    depth = 0
    for index in range(start, len(tokens)):
        text = tokens[index][0]
        last = index + 1 == len(tokens) or tokens[index + 1][3]
        if depth == 0 and text == "{" and last:
            return index
        depth += (text in OPEN) - (text in CLOSE)
    return None


def pattern(tokens: list[str], own) -> tuple:
    tokens = split(tokens, "as")[0]
    if not tokens:
        return OTHER
    if tokens[0] == "#(":
        return ("tuple", [pattern(part, own) for part in split(tokens[1:-1], ",") if part])
    qualifier = None
    if len(tokens) > 2 and tokens[1] == ".":
        qualifier, tokens = tokens[0], tokens[2:]
    name = tokens[0]
    if name[0].isupper():
        arguments = {}
        for index, part in enumerate(split(tokens[2:-1], ",")):
            key = index
            if len(part) > 1 and part[1] == ":":
                key, part = part[0], part[2:] or ["_"]
            if part and part[0] != "..":
                arguments[key] = pattern(part, own)
        return ("constructor", own(qualifier, name), name, arguments)
    if len(tokens) == 1 and (name[0] == "_" or name[0].islower()):
        return WILD
    return OTHER


def names_ours(node: tuple) -> bool:
    """Does the pattern name a constructor of a type of this repository?"""
    if node[0] == "tuple":
        return any(names_ours(part) for part in node[1])
    if node[0] != "constructor":
        return False
    return node[1] or any(names_ours(part) for part in node[3].values())


def hiding(column: list[tuple[tuple, int, bool]]) -> Iterator[int]:
    """Lines where `_` or a name stands for constructors of our own types."""
    if any(names_ours(node) for node, _, _ in column):
        yield from (line for node, line, guarded in column if node == WILD and not guarded)
    positions: dict = {}
    for node, line, guarded in column:
        if node[0] == "tuple":
            for index, part in enumerate(node[1]):
                positions.setdefault(("#", index), []).append((part, line, guarded))
        elif node[0] == "constructor":
            for key, part in node[3].items():
                positions.setdefault((node[2], key), []).append((part, line, guarded))
    for inner in positions.values():
        yield from hiding(inner)


def catch_alls(code: str, own) -> list[int]:
    """One line number for each clause of each `case` that hides variants.

    `own(qualifier, name)` says whether a constructor belongs to this repository.
    """
    lines = []
    for case in clauses(code):
        columns: list[list] = []
        for line, tokens in case:
            before_guard = split(tokens, "if")
            guarded = len(before_guard) > 1
            for alternative in split(before_guard[0], "|"):
                for index, part in enumerate(split(alternative, ",")):
                    if index == len(columns):
                        columns.append([])
                    columns[index].append((pattern(part, own), line, guarded))
        lines.extend({line for column in columns for line in hiding(column)})
    return sorted(lines)


def resolver(module: str, code: str, declared: dict[str, set[str]]):
    """`own` for one module, from the constructors that each module declares."""
    aliases, imported = {}, {}
    for match in IMPORT.finditer(code):
        path = match[1]
        aliases[match[3] or path.rsplit("/", 1)[-1]] = path
        for item in (match[2] or "").split(","):
            words = item.split()
            if words and words[0] != "type" and words[0][0].isupper():
                imported[words[-1]] = (path, words[0])

    def own(qualifier: str | None, name: str) -> bool:
        if qualifier:
            path = aliases.get(qualifier)
        elif name in imported:
            path, name = imported[name]
        else:
            path = module
        return name in declared.get(path, ())

    return own
