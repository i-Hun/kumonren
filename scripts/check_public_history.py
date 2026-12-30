"""Check every outgoing Git commit before publishing this repository."""

import argparse
import os
import re
import subprocess
import sys
import unicodedata


OWNER_EMAILS = (b"nagornyy.o@gmail.com", b"i.hun@ya.ru")
IDENTITIES = tuple(b"Oleg Nagornyy <" + email + b">" for email in OWNER_EMAILS)
GITHUB_COMMITTER = b"GitHub <noreply@github.com>"
OID = re.compile(rb"(?:[0-9a-f]{40}|[0-9a-f]{64})")

AI_TRAILER = re.compile(
    r"^[ \t]*(?:ai[- ](?:assisted|generated|authored|attribution)(?:[- ]by)?|"
    r"(?:llm|model)[- ](?:assisted|generated|authored)[- ]by)[ \t]*:",
    re.IGNORECASE | re.MULTILINE,
)
ATTRIBUTION = re.compile(
    r"^[ \t]*(?:co[- ]?author(?:ed)?|author(?:ed)?|commit(?:ted)?|written|"
    r"assisted|generated|created|reviewed|contributed|implemented|paired|"
    r"signed[- ]off)[- ](?:by|with|using)[ \t]*:([^\n]*(?:\n[ \t]+[^\n]*)*)",
    re.IGNORECASE | re.MULTILINE,
)
AI_NAME = re.compile(
    r"\b(?:ai|llm|claude(?:code)?|anthropic|openai|codex|chat[- ]?gpt|copilot|gemini|cursor|"
    r"windsurf|aider|devin|opencode|deepseek|cline|qwen|grok)\b", re.IGNORECASE,
)
CLAUDE_SIGNATURE = re.compile(
    r"\b(?:generated|authored|co-authored|written|assisted|created|made|implemented)"
    r"\s+(?:by|with(?:\s+the\s+help\s+of)?|using)\s+[^\w]*claude(?:code)?\b",
    re.IGNORECASE,
)

DOCUMENT_NAMES = {b"vision", b"roadmap", b"references", b"comparison"}
DOCUMENT_EXTENSIONS = {
    b"adoc", b"asciidoc", b"csv", b"doc", b"docx", b"htm", b"html", b"json", b"jsonl",
    b"markdown", b"md", b"mdx", b"odt", b"org", b"pdf", b"rst", b"rtf", b"toml",
    b"tsv", b"txt", b"xls", b"xlsx", b"xml", b"yaml", b"yml",
}
RESERVED_DIRECTORIES = {
    b"archive", b"archives", b"internal", b"internal-plans", b"internal_plans",
    b"planning", b"plans", b"reports",
}
RESERVED_DOC_DIRECTORIES = RESERVED_DIRECTORIES | {b"acceptance", b"adr", b"spec", b"specs"}
PRIVATE_MARKERS = {
    b".private", b".internal", b".planning",
    b".private-repo", b".private_repo", b".private-repository", b".private_repository",
    b".internal-repo", b".internal_repo", b"private-repo", b"private_repo",
    b"private-repository", b"private_repository", b"internal-repo", b"internal_repo",
}
RETIRED_PATHS = {
    b"scripts/i1_judge.py",
    b"release/1.0.0/gates.yaml",
    b"test/scenarios/compare_agents",
    b"test/scenarios/compare_reports/trials.py",
    b"kumonren-ui/site/app/components/home/homereplay.vue",
    b"kumonren-ui/site/app/pages/replay.vue",
    b"kumonren-ui/site/app/pages/roadmap.vue",
    b"kumonren-ui/site/content/replay.ts",
    b"kumonren-ui/site/content/roadmap.ts",
    b"kumonren-ui/site/server/api/decisions.get.ts",
    b"kumonren-ui/site/server/api/roadmap.get.ts",
}
GIT_ENV = {key: value for key, value in os.environ.items() if not key.startswith("GIT_TRACE")}
GIT_ENV.update(
    GIT_ALLOW_PROTOCOL="", GIT_NO_LAZY_FETCH="1", GIT_NO_REPLACE_OBJECTS="1",
    GIT_GRAFT_FILE=os.devnull, GIT_TERMINAL_PROMPT="0",
    GIT_TRACE2="0", GIT_TRACE2_EVENT="0", GIT_TRACE2_PERF="0",
)


class Rejected(Exception):
    """A diagnostic that is safe to print without quoting Git data."""


class Parser(argparse.ArgumentParser):
    def error(self, _message):
        self.exit(2, "public history: invalid arguments; see --help\n")


def git(*args, absent_ok=False):
    result = subprocess.run(
        ["git", *args], env=GIT_ENV, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL, check=False,
    )
    if result.returncode == 0:
        return result.stdout
    if absent_ok and result.returncode == 1:
        return None
    raise Rejected("could not verify history")


def resolve(revision):
    oid = git("rev-parse", "--verify", "--end-of-options", revision + "^{commit}").strip()
    if not OID.fullmatch(oid):
        raise Rejected("could not verify history")
    return oid.decode("ascii")


def check_ancestor(base, head, label):
    if git("merge-base", "--is-ancestor", base, head, absent_ok=True) is None:
        raise Rejected(f"{label} is not an ancestor of head")


def reserved_path(path, is_tree):
    path = path.lower()
    if path in RETIRED_PATHS or path.startswith(b"test/scenarios/compare_agents/"):
        return True
    parts = path.split(b"/")
    if (len(parts) > 1 or is_tree) and parts[0] in RESERVED_DIRECTORIES:
        return True
    if any(part in PRIVATE_MARKERS or part.rpartition(b".")[0] in PRIVATE_MARKERS for part in parts):
        return True
    for index, part in enumerate(parts[:-1]):
        if part == b"docs":
            subdir = parts[index + 1]
            if subdir in RESERVED_DOC_DIRECTORIES:
                return True
            if subdir == b"guide" and len(parts) > index + 2 and parts[index + 2].startswith(b"compare-"):
                return True
    name, dot, _ = parts[-1].partition(b".")
    return name in DOCUMENT_NAMES and (
        b"docs" in parts[:-1]
        or (not is_tree and (not dot or parts[-1].rpartition(b".")[2] in DOCUMENT_EXTENSIONS))
    )


def commit_identity(oid, fields, role):
    values = fields.get(role, ())
    if len(values) != 1:
        raise Rejected(f"{oid}: incorrect {role.decode()} identity")
    return values[0].rsplit(b" ", 2)[0]


def check_commit(oid, base, parent_count):
    raw = git("cat-file", "commit", oid)
    headers, separator, message = raw.partition(b"\n\n")
    if not separator:
        raise Rejected("could not verify history")
    fields = {}
    for line in headers.split(b"\n"):
        key, _, value = line.partition(b" ")
        fields.setdefault(key, []).append(value)
    if base and b"parent" not in fields:
        raise Rejected(f"{oid}: outgoing history contains an unrelated root")
    author = commit_identity(oid, fields, b"author")
    committer = commit_identity(oid, fields, b"committer")
    github_merge = parent_count == 2 and committer == GITHUB_COMMITTER
    if github_merge:
        name, _, email = author.partition(b"<")
        valid_author = name.endswith(b" ") and email[-1:] == b">" and email[:-1] in OWNER_EMAILS
    else:
        valid_author = author in IDENTITIES
    if not valid_author:
        raise Rejected(f"{oid}: incorrect author identity")
    if not github_merge and committer not in IDENTITIES:
        raise Rejected(f"{oid}: incorrect committer identity")
    try:
        encoding = fields.get(b"encoding", [b"utf-8"])[0].decode("ascii")
        text = unicodedata.normalize("NFKC", message.decode(encoding))
    except (ValueError, LookupError):
        raise Rejected(f"{oid}: could not read commit message") from None
    if (AI_TRAILER.search(text) or CLAUDE_SIGNATURE.search(text)
            or any(AI_NAME.search(trailer[1]) for trailer in ATTRIBUTION.finditer(text))):
        raise Rejected(f"{oid}: AI attribution in commit message")

    entries = git("ls-tree", "--full-tree", "-r", "-t", "-z", oid)
    for entry in entries.split(b"\0")[:-1]:
        meta, separator, path = entry.partition(b"\t")
        if not separator:
            raise Rejected("could not verify history")
        if reserved_path(path, meta.startswith(b"040000 ")):
            raise Rejected(f"{oid}: internal path in commit tree")


def check_history(args):
    if git("rev-parse", "--is-shallow-repository").strip() != b"false":
        raise Rejected("a complete Git history is required")
    head = resolve(args.head)
    base = resolve(args.base) if args.base is not None else None
    if base is not None and not args.pull_request:
        check_ancestor(base, head, "base")
    if args.destination is not None:
        check_ancestor(resolve(args.destination), head, "destination")

    exclusions = ("^" + base,) if base is not None else ()
    # With no path filter, Git reports actual parents even across the excluded base.
    commits = git("rev-list", "--parents", head, *exclusions, "--").splitlines()
    for row in commits:
        oids = row.split()
        if not oids or any(not OID.fullmatch(oid) for oid in oids):
            raise Rejected("could not verify history")
        check_commit(oids[0].decode("ascii"), base, parent_count=len(oids) - 1)


def main():
    parser = Parser(prog="check_public_history.py", description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--base", help="approved public base revision")
    mode.add_argument("--full-history", action="store_true", help="check every reachable commit")
    parser.add_argument("--head", default="HEAD", help="tip to publish (default: HEAD)")
    parser.add_argument("--destination", help="existing branch tip; must be an ancestor of head")
    parser.add_argument("--pull-request", action="store_true", help="allow the public base to have advanced")
    args = parser.parse_args()
    if (args.pull_request and (args.base is None or args.destination is not None)
            or args.destination is not None and args.base is None):
        parser.error("incompatible history modes")
    try:
        check_history(args)
    except Rejected as failure:
        print(f"public history: {failure}", file=sys.stderr)
        return 1
    except OSError:
        print("public history: could not verify history", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
