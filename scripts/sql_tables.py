"""Finds the tables and schemas that SQL uses. No grammar, only tokens.

`violations(sql, owner, others)` yields (line, text). A construct this file
cannot follow, such as a quoted name or dynamic SQL, is a violation too.
"""

from __future__ import annotations

import re
from collections.abc import Iterator

TOKEN = re.compile(
    r"(?P<skip>\s+|--[^\n]*)"
    r"|(?P<string>\be'(?:\\.|''|[^'\\])*'|'(?:''|[^'])*')"
    r"|(?P<body>\$(?:[^\W\d]\w*)?\$)"
    r"|(?P<name>[^\W\d][\w$]*)"
    r"|(?P<other>\$\d+|\d[\w.]*|.)",
    re.I | re.S,
)
# Functions whose arguments contain the word `from`.
FROM_ARGUMENT = {"extract", "substring", "trim", "overlay", "position"}
# `update` and `truncate` after these words do not start a statement.
NOT_A_STATEMENT = {"for", "key", "do", "on", "before", "after", "or", "of"}
# In a function body a statement starts after these words.
BLOCKS = {"begin", "then", "else", "loop", "atomic"}
KINDS = {"table", "view", "index", "sequence", "type", "domain", "function", "procedure", "aggregate"}
ON_TABLE = {"index", "trigger", "policy", "rule"}
LISTS = {"from", "using", "truncate"}
CLAUSES = {
    "where", "group", "having", "window", "order", "limit", "offset", "fetch", "for",
    "union", "except", "intersect", "returning", "set", "when", "select", "values",
}
FILLER = {"only", "lateral", "concurrently", "if", "not", "exists", "table"}


def tokens(sql: str) -> list[tuple[str, int, bool]]:
    """(text, line, is a name) without spaces and comments; a string is one quote."""
    found, line, position = [], 1, 0
    while position < len(sql):
        if sql.startswith("/*", position):
            end = comment_end(sql, position)
        else:
            match = TOKEN.match(sql, position)
            end = match.end()
            # The body of a function is read like any other SQL.
            word = {"string": "'", "body": ";"}.get(match.lastgroup, match.group().lower())
            if match.lastgroup != "skip":
                found.append((word, line, match.lastgroup == "name"))
        line += sql.count("\n", position, end)
        position = end
    return found


def comment_end(sql: str, position: int) -> int:
    """PostgreSQL nests /* comments */."""
    depth = 0
    for mark in re.compile(r"/\*|\*/").finditer(sql, position):
        depth += 1 if mark.group() == "/*" else -1
        if depth == 0:
            return mark.end()
    return len(sql)


def violations(sql: str, owner: str, others: set[str]) -> Iterator[tuple[int, str]]:
    words = tokens(sql)
    text = lambda i: words[i][0] if 0 <= i < len(words) else ""

    for i, (word, line, name) in enumerate(words):
        if word == '"':
            yield line, "a quoted name cannot be checked, do not use it"
            return
        if word == "'" and (text(i - 1) in {"as", "do"} or text(i - 3) == "do"):
            yield line, "write the body of a function between $$"
        if word == "execute" and text(i + 1) not in {"function", "procedure", "on"}:
            yield line, "dynamic SQL cannot be checked, do not use it"
        if word == "search_path":
            yield line, "do not change search_path, write the schema"
        if name and word in others and text(i + 1) == "." and text(i - 1) != ".":
            yield line, f"{word}.{text(i + 2)} does not belong to {owner}"

    local = common_table_expressions(words)
    for i in relations(words):
        first, line, _ = words[i]
        if text(i + 1) == ".":
            if first != owner and first not in others:
                yield line, f"{first}.{text(i + 2)} does not belong to {owner}"
        elif first not in local:
            yield line, f"write {owner}.{first}, tables need their schema"
    for i, (word, line, _) in enumerate(words):
        if word == "schema":
            j = i + 1
            while text(j) in FILLER:
                j += 1
            if text(j) != owner:
                yield line, f"schema {text(j)} does not belong to {owner}"


def common_table_expressions(words: list[tuple[str, int, bool]]) -> set[str]:
    """Names from `with name (columns) as (`."""
    line = " ".join(word for word, _, _ in words)
    pattern = r"([^\W\d][\w$]*) (?:\( [\w$ ,]+ \) )?as (?:not )?(?:materialized )?\("
    return set(re.findall(pattern, line))


def relations(words: list[tuple[str, int, bool]]) -> Iterator[int]:
    """Positions where a table, view or other named object is expected."""
    text = lambda i: words[i][0] if 0 <= i < len(words) else ""

    def relation(i: int, may_be_function: bool) -> int | None:
        while text(i) in FILLER or (text(i) == "(" and text(i + 1) not in {"select", "with", "values"}):
            i += 1
        if not (0 <= i < len(words) and words[i][2]):
            return None
        return None if may_be_function and text(i + 1) == "(" else i

    # For every open parenthesis: the word before it, and whether a comma at
    # this depth is followed by one more table.
    before, in_list = [""], [False]
    statement: list[str] = []
    for i, (word, _, _) in enumerate(words):
        found = None
        if word == "(":
            before.append(text(i - 1))
            # `from (a.t join b.t on true)` continues the list inside.
            in_list.append(in_list[-1] and text(i - 1) in LISTS | {",", "join", "("})
            continue
        if word == ")":
            if len(before) > 1:
                before.pop()
                in_list.pop()
            continue
        if word == ";":
            before, in_list, statement = [""], [False], []
            continue
        if word in BLOCKS and statement[:1] != ["merge"]:
            statement = []
            continue
        head = statement[0] if statement else word
        if word == "," and in_list[-1]:
            found = relation(i + 1, True)
        elif word == "from":
            argument = before[-1] in FROM_ARGUMENT
            compared = text(i - 1) == "distinct" and text(i - 2) in {"is", "not"}
            if not argument and not compared and head not in {"revoke"}:
                in_list[-1] = True
                found = relation(i + 1, True)
        elif word == "using" and head in {"delete", "merge"}:
            in_list[-1] = True
            found = relation(i + 1, True)
        elif word == "join":
            in_list[-1] = True
            found = relation(i + 1, True)
        elif word in {"into", "references"}:
            found = relation(i + 1, False)
        elif word in {"update", "truncate"} and text(i - 1) not in NOT_A_STATEMENT and head != "merge":
            in_list[-1] = word == "truncate"
            found = relation(i + 1, False)
        elif word in {"copy", "lock"} and not statement:
            in_list[-1] = word == "lock"
            found = relation(i + 1, False)
        elif word == "table" and head not in {"create", "alter", "drop", "truncate", "lock", "comment", "grant", "revoke"}:
            found = relation(i + 1, False)
        elif word in KINDS and head in {"create", "alter", "drop"} and len(before) == 1 and not set(statement) & KINDS:
            in_list[-1] = head == "drop"
            if not (word == "index" and head == "create"):
                found = relation(i + 1, False)
        elif word == "on" and "on" not in statement and (
            head in {"comment", "grant", "revoke"} or head == "create" and set(statement) & ON_TABLE
        ):
            if text(i + 1) not in {"schema", "column", "constraint", "all"}:
                target = i + 1
                while text(target) in KINDS:
                    target += 1
                found = relation(target, False)
        elif word in CLAUSES:
            in_list[-1] = False
        if words[i][2]:
            statement.append(word)
        if found is not None:
            yield found
