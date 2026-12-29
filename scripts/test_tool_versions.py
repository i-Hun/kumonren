#!/usr/bin/env python3
"""Exercise the guard on an isolated set of matching pins and one change at a time."""

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from tool_versions import checked_versions

GUARD = Path(__file__).resolve().with_name("tool_versions.py")
MISE = "mise.toml"
DOCKER = "deploy/app.Dockerfile"
PACKAGE = "kumonren-ui/package.json"
COMPANY = "kumonren-ui/e2e/company.yaml"
COMPOSE = "kumonren-ui/e2e/compose.yaml"
DIGEST = "@sha256:" + "a" * 64
NODE = f"node:24.1.2-alpine{DIGEST}"
FILES = {
    MISE: """[tools]
erlang = "28.3"
elixir = "1.19.1-otp-28"
gleam = "1.12.3"
node = "24.1.2"
pnpm = "10.2.3"
""",
    DOCKER: f"""FROM {NODE} AS ui
RUN npm install --global pnpm@10.2.3
FROM elixir:1.19.1-otp-28-alpine{DIGEST} AS build
ARG GLEAM_VERSION=1.12.3
FROM erlang:28.3-alpine{DIGEST} AS runtime
""",
    PACKAGE: '{"engines": {"node": "24.1.2"}, "packageManager": "pnpm@10.2.3"}',
    COMPANY: f"services:\n  company:\n    image: {NODE}\n",
    COMPOSE: f"services:\n  e2e-provider:\n    image: {NODE}\n",
}


class ToolVersionsTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        for name, text in FILES.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)

    def rejected(self, name, changes):
        for path, text in changes.items():
            (self.root / path).write_text(text)
        try:
            with self.assertRaises((ValueError, TypeError)) as error:
                checked_versions(self.root)
            self.assertIn(name, str(error.exception))
        finally:
            for path in changes:
                (self.root / path).write_text(FILES[path])

    def run_guard(self):
        output = self.root / "output"
        output.write_text("existing=value\n")
        result = subprocess.run(
            [sys.executable, GUARD],
            cwd=self.root,
            check=False,
            capture_output=True,
            text=True,
            env={**os.environ, "GITHUB_OUTPUT": str(output)},
        )
        return result, output.read_text()

    def test_drift_fails_without_publishing_any_versions(self):
        (self.root / PACKAGE).write_text(FILES[PACKAGE].replace("pnpm@", "npm@"))
        result, output = self.run_guard()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(PACKAGE, result.stderr)
        self.assertEqual(output, "existing=value\n")

    def test_output_for_the_installers(self):
        result, output = self.run_guard()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertCountEqual(
            output.splitlines(),
            [
                "existing=value",
                "erlang=28.3",
                "elixir=1.19.1",
                "gleam=1.12.3",
                "node=24.1.2",
                "pnpm=10.2.3",
            ],
        )

    def test_mise_requires_one_string_pin_per_tool(self):
        for line in FILES[MISE].splitlines()[1:]:
            for change in ("", f"{line}\n{line}", line.split("=")[0] + "= 123"):
                with self.subTest(line=line, change=change):
                    self.rejected(MISE, {MISE: FILES[MISE].replace(line, change)})

    def test_non_numeric_pins_fail_even_if_all_copies_agree(self):
        for pin, bad in (
            ("28.3", "28.x"),
            ("1.19.1", "latest"),
            ("1.12.3", "1.12"),
            ("24.1.2", "^24.1.2"),
            ("10.2.3", "10.2.3;id"),
        ):
            with self.subTest(pin=pin):
                changes = {k: v.replace(pin, bad) for k, v in FILES.items()}
                self.rejected(MISE, changes)

    def test_elixir_requires_the_erlang_major_even_when_docker_agrees(self):
        for suffix in ("", "-otp-27"):
            with self.subTest(suffix=suffix):
                changes = {k: FILES[k].replace("-otp-28", suffix) for k in (MISE, DOCKER)}
                self.rejected(MISE, changes)

    def test_each_image_or_build_pin_must_appear_once_and_match(self):
        for name in (DOCKER, COMPANY, COMPOSE):
            for line in FILES[name].splitlines():
                if name != DOCKER and "image:" not in line:
                    continue
                for change in ("# " + line, f"{line}\n{line}", line.replace(".", ".9", 1)):
                    with self.subTest(name=name, change=change):
                        self.rejected(name, {name: FILES[name].replace(line, change)})
        self.rejected(DOCKER, {DOCKER: FILES[DOCKER].replace("-otp-28", "-otp-27")})

    def test_package_pins_must_appear_once_and_match(self):
        for key, value in (("node", "24.1.2"), ("packageManager", "pnpm@10.2.3")):
            for change in ('"other"', f'"{key}": "{value}", "{key}"'):
                with self.subTest(key=key, change=change):
                    self.rejected(PACKAGE, {PACKAGE: FILES[PACKAGE].replace(f'"{key}"', change)})
            self.rejected(PACKAGE, {PACKAGE: FILES[PACKAGE].replace(value, "0.0.1")})


if __name__ == "__main__":
    unittest.main()
