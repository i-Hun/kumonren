#!/usr/bin/env python3
"""Check the repository's tool pins and publish installer versions from mise.toml."""

import json
import os
import re
import sys
import tomllib
from pathlib import Path

VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"
PINS = {
    "erlang": r"[0-9]+(?:\.[0-9]+)+",
    "elixir": VERSION + r"-otp-[0-9]+",
    "gleam": VERSION,
    "node": VERSION,
    "pnpm": VERSION,
}


def mise_versions(root):
    try:
        tools = tomllib.loads((root / "mise.toml").read_text()).get("tools")
    except tomllib.TOMLDecodeError as error:
        raise ValueError(f"mise.toml: {error}") from error
    if not isinstance(tools, dict):
        raise TypeError("mise.toml: expected a [tools] table")

    versions = {}
    for name, pattern in PINS.items():
        pin = tools.get(name)
        if not isinstance(pin, str) or not re.fullmatch(pattern, pin):
            raise ValueError(f"mise.toml: expected an exact {name} version string, got {pin!r}")
        versions[name] = pin

    otp = versions["elixir"].split("-otp-")[1]
    if otp != versions["erlang"].split(".")[0]:
        raise ValueError(f"mise.toml: Elixir OTP {otp} does not match Erlang {versions['erlang']}")
    return versions


def check_pin(path, text, tool, pattern, expected):
    # Count declarations, not just matches for the expected version.
    pins = re.findall(rf"^[ \t]*{pattern}[ \t]*$", text, re.MULTILINE)
    if pins != [expected]:
        raise ValueError(f"{path}: expected one {tool} pin {expected!r}, found {pins!r}")


def check_images(root, versions):
    path = root / "deploy/app.Dockerfile"
    docker = path.read_text()
    for tool in ("node", "elixir", "erlang"):
        check_pin(
            path,
            docker,
            tool,
            rf"(?i:FROM)[ \t]+{tool}:([^@ \t\n]+)(?:@\S+)?(?:[ \t]+(?i:AS)[ \t]+\S+)?",
            versions[tool] + "-alpine",
        )
    check_pin(path, docker, "gleam", r"(?i:ARG)[ \t]+GLEAM_VERSION=(\S+)", versions["gleam"])
    check_pin(
        path,
        docker,
        "pnpm",
        r"(?i:RUN)[ \t]+npm[ \t]+install[ \t]+--global[ \t]+pnpm@(\S+)",
        versions["pnpm"],
    )
    for name in ("company", "compose"):
        path = root / f"kumonren-ui/e2e/{name}.yaml"
        check_pin(
            path,
            path.read_text(),
            "node",
            r"""image:[ \t]+['"]?node:([^@'"\s]+)(?:@[^'"\s]+)?['"]?(?:[ \t]+#.*)?""",
            versions["node"] + "-alpine",
        )


def unique_keys(pairs):
    # The default JSON decoder silently takes the last value of a repeated key.
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate key {key!r}")
        result[key] = value
    return result


def check_package(root, versions):
    path = root / "kumonren-ui/package.json"
    try:
        package = json.loads(path.read_text(), object_pairs_hook=unique_keys)
    except ValueError as error:
        raise ValueError(f"{path}: {error}") from error
    if not isinstance(package, dict):
        raise TypeError(f"{path}: expected a JSON object")
    engines = package.get("engines")
    if not isinstance(engines, dict) or engines.get("node") != versions["node"]:
        raise ValueError(f"{path}: expected engines.node {versions['node']}")
    if package.get("packageManager") != "pnpm@" + versions["pnpm"]:
        raise ValueError(f"{path}: expected packageManager pnpm@{versions['pnpm']}")


def checked_versions(root):
    versions = mise_versions(root)
    check_images(root, versions)
    check_package(root, versions)
    versions["elixir"] = versions["elixir"].split("-otp-")[0]
    return versions


def main():
    versions = checked_versions(Path.cwd())
    output = "".join(f"{tool}={version}\n" for tool, version in versions.items())
    print(output, end="")
    if path := os.environ.get("GITHUB_OUTPUT"):
        with open(path, "a") as file:
            file.write(output)


if __name__ == "__main__":
    try:
        main()
    except (OSError, TypeError, ValueError) as error:
        sys.exit(str(error))
