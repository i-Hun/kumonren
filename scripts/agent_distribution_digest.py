#!/usr/bin/env python3
"""Print the inventory SHA-256 of a clean, detached, local Git checkout."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess


SKILL_PATH = re.compile(rb"skills/[a-z][a-z0-9-]{0,47}/SKILL\.md")
GIT_ENV = {**os.environ, "GIT_NO_LAZY_FETCH": "1", "GIT_TERMINAL_PROMPT": "0"}


class Refused(Exception):
    pass


def git(root, *args, limit=0, status=0):
    command = ["git", "--no-replace-objects", "-c", "core.fsmonitor=false", "-C", root, *args]
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          env=GIT_ENV) as child:
        data = child.stdout.read(limit + 1)
        if len(data) > limit:
            child.kill()
            raise Refused("the checkout exceeds the distribution limits")
        if child.wait() != status:
            raise Refused("use a clean, detached checkout with all objects available locally")
    return data


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def inventory(root):
    git(root, "symbolic-ref", "--quiet", "HEAD", limit=4096, status=1)
    if git(root, "rev-parse", "--show-prefix", limit=4096) != b"\n":
        raise Refused("pass the root of the reviewed checkout")
    git(root, "diff-index", "--cached", "--quiet", "--no-ext-diff", "HEAD", "--")
    records = git(root, "ls-tree", "--full-tree", "-rz", "HEAD", limit=2048)
    rows = records.split(b"\0")[:-1]
    if not 1 <= len(rows) <= 14:
        raise Refused("the checkout must contain only the v1 distribution files")
    fields = []
    wanted = set()
    directories = {root}
    for row in rows:
        header, raw_path = row.split(b"\t", 1)
        mode, kind, blob = header.split()
        limit = {b"kumonren-agent.json": 32_768, b"instructions.md": 16_000}.get(raw_path)
        if limit is None and SKILL_PATH.fullmatch(raw_path):
            limit = 65_536
        if mode != b"100644" or kind != b"blob" or limit is None:
            raise Refused("only declared, non-executable v1 distribution files are allowed")
        content = git(root, "cat-file", "blob", blob.decode("ascii"), limit=limit)
        path = raw_path.decode("ascii")
        parent = root
        for component in path.split("/")[:-1]:
            parent /= component
            if parent not in directories:
                if not stat.S_ISDIR(parent.lstat().st_mode):
                    raise Refused("the working tree does not match the reviewed commit")
                directories.add(parent)
        file = root / path
        info = file.lstat()
        if not stat.S_ISREG(info.st_mode) or info.st_size != len(content):
            raise Refused("the working tree does not match the reviewed commit")
        if info.st_mode & 0o111 or file.read_bytes() != content:
            raise Refused("the working tree does not match the reviewed commit")
        wanted.add(file)
        fields.append((path, sha256(content)))
    if (root / "kumonren-agent.json") not in wanted:
        raise Refused("the checkout must contain kumonren-agent.json")
    for directory in directories:
        for entry in directory.iterdir():
            if entry == root / ".git" or entry in wanted:
                continue
            if entry not in directories or not stat.S_ISDIR(entry.lstat().st_mode):
                raise Refused("the checkout contains untracked or non-regular entries")
    flat = [value for pair in sorted(fields) for value in pair]
    return sha256(json.dumps(flat, separators=(",", ":")).encode("ascii"))


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("checkout", type=Path, help="root of the local reviewed checkout")
    args = cli.parse_args()
    try:
        digest = inventory(args.checkout.resolve())
    except Refused as error:
        cli.exit(1, f"distribution digest: {error}\n")
    except (OSError, ValueError):
        cli.exit(1, "distribution digest: could not read the reviewed checkout\n")
    print(digest)


if __name__ == "__main__":
    main()
