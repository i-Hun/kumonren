#!/usr/bin/env python3
"""Runs the commands of the install guide, as CI does.

One command:  python3 scripts/guide.py GROUP

GROUP names the blocks of docs/guide/install.md that start with ```sh run=GROUP.
They run in their order in one shell, from the root of the repository.
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GUIDE = ROOT / "docs" / "guide" / "install.md"
BLOCK = re.compile(r"^```sh run=(\S+)\n(.*?)^```$", re.MULTILINE | re.DOTALL)


def commands(text: str, group: str) -> str:
    return "".join(body for name, body in BLOCK.findall(text) if name == group)


def main(group: str) -> int:
    script = commands(GUIDE.read_text(encoding="utf-8"), group)
    if not script:
        print(f"no block `sh run={group}` in {GUIDE.relative_to(ROOT)}", file=sys.stderr)
        return 1
    return subprocess.run(["bash", "-euo", "pipefail", "-c", script], cwd=ROOT).returncode


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: guide.py GROUP")
    raise SystemExit(main(sys.argv[1]))
