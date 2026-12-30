#!/usr/bin/env python3
"""Which CI jobs a change needs (`select`) and whether they all passed (`verdict`)."""

import json
import os
import re
import subprocess
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# PRs exercise ordinary hub and engine changes in Compose, not on a cluster.
BUILDS = {
    "compose": {"apps/hub", "apps/engine", "apps/launcher", "apps/cli"},
    "ui-e2e": {"apps/hub", "apps/engine", "apps/launcher"},
    "kind": {"packages/sandbox", "apps/launcher"},
    "scenario": {"apps/hub", "apps/engine"},
    "mcp-hub": {"apps/hub", "apps/engine"},
    "sign-in": {"apps/hub"},
    "queue-nodes": {"packages/jobs"},
}
JOBS = ["gleam", "ui", *BUILDS]

COMPOSE = {"compose", "ui-e2e", "scenario", "sign-in", "mcp-hub"}
SCENARIOS = {
    "advisor": {"scenario"},
    "compare_reports": {"scenario"},
    "load": {"scenario"},
    "turn_signals": {"scenario"},
    "sign_in": {"sign-in", "kind"},
    "mcp_hub": {"mcp-hub"},
    "mcp_server": {"compose"},
    "mcp_work": {"compose"},
    "queue_nodes": {"queue-nodes"},
    # No CI job runs these.
    "memory_recall": set(),
    "turn_workers": set(),
}


def projects_of(root):
    """Every Gleam project and the projects its gleam.toml depends on by path."""
    graph = {}
    for manifest in sorted(root.glob("apps/*/gleam.toml")) + sorted(root.glob("packages/*/gleam.toml")):
        config = tomllib.loads(manifest.read_text())
        dependencies = config.get("dependencies", {}) | config.get("dev_dependencies", {})
        graph[manifest.parent.relative_to(root).as_posix()] = {
            (manifest.parent / d["path"]).resolve().relative_to(root.resolve()).as_posix()
            for d in dependencies.values()
            if isinstance(d, dict) and "path" in d
        }
    return graph


def with_dependents(graph, project):
    found = {project}
    while more := {p for p, needs in graph.items() if needs & found} - found:
        found |= more
    return found


def everything(root):
    return sorted(projects_of(root)), list(JOBS)


def outside_projects(path):
    """(jobs, projects whose tests read the file) of a path, or None for everything."""
    parts = path.split("/")
    if path == "docs/openapi.json":
        return {"ui"}, {"apps/hub", "apps/cli"}
    # CI runs the install guide and builds the sandbox with the other two.
    if path in {
        "docs/guide/install.md",
        "docs/guide/browser.md",
        "docs/guide/documents.md",
    }:
        return {"compose", "kind"}, set()
    if path.startswith("test/replay/"):
        return set(), {"apps/hub"}
    if parts[0] == "kumonren-ui":
        return {"ui", "ui-e2e"}, set()
    if parts[:2] == ["test", "scenarios"] and len(parts) > 3 and parts[2] in SCENARIOS:
        return SCENARIOS[parts[2]], set()
    if parts[0] == "deploy":
        if path.startswith(("deploy/kind/", "deploy/admission/")):
            return {"kind"}, set()
        if path.startswith("deploy/helm/"):
            return {"kind", "sign-in"}, set()
        if path.startswith("deploy/compose/"):
            reports = path.startswith("deploy/compose/reports/")
            return COMPOSE, {"apps/hub"} if reports else set()
        sandbox = path.startswith("deploy/sandbox/")
        readers = {"packages/sandbox", "packages/agent_loop", "apps/launcher"}
        return COMPOSE | {"kind"}, readers if sandbox else set()
    if (
        re.fullmatch(r"[^/]+\.md|docs/.+\.md|LICENSE|NOTICE", path)
        or parts[0] == "prototypes"
    ):
        return set(), set()
    return None


def migration_owner(path):
    match = re.fullmatch(
        r"migrations/[0-9]{4}_([a-z]+(?:_[a-z]+)*)(?:__[a-z0-9]+(?:_[a-z0-9]+)*)?\.sql",
        path,
    )
    return f"packages/{match[1]}" if match else None


def select(root, event, changed):
    if event != "pull_request":
        return everything(root)
    graph = projects_of(root)
    built, tested, jobs = set(), set(), set()
    for path in changed:
        project = "/".join(path.split("/")[:2])
        if project in graph and path != project:
            built |= with_dependents(graph, project)
            # Cluster adapters also live outside the sandbox and launcher projects.
            if re.search(r"/(sandbox|launcher)([._/]|$)", path):
                jobs.add("kind")
        elif path.startswith("migrations/"):
            owner = migration_owner(path)
            if owner not in graph:
                return everything(root)
            built |= with_dependents(graph, owner) | {"apps/hub"}
        elif path.startswith(("apps/", "packages/")) or (other := outside_projects(path)) is None:
            return everything(root)
        else:
            jobs |= other[0]
            tested |= other[1]
    jobs |= {job for job, needs in BUILDS.items() if needs & built}
    projects = built | tested
    if projects:
        jobs.add("gleam")
    return sorted(projects), [job for job in JOBS if job in jobs]


def verdict(needs, selected):
    """The jobs that make the run fail."""
    try:
        results = {job: need["result"] for job, need in json.loads(needs).items()}
        selected = json.loads(selected)
        if not isinstance(selected, list):
            raise TypeError
        expected = {job: "success" if job in selected else "skipped" for job in results}
        expected |= {job: "success" for job in [*selected, "rules"]}
    except (ValueError, TypeError, KeyError, AttributeError):
        return ["unreadable NEEDS or JOBS"]
    return sorted(job for job, result in expected.items() if results.get(job) != result)


def main(command):
    if command == "select":
        event, changed = os.environ["EVENT"], []
        if event == "pull_request":
            # The checkout is the merge commit: HEAD^1 is the base branch.
            diff = ["git", "diff", "--name-only", "--no-renames", "-z", "HEAD^1", "HEAD"]
            out = subprocess.run(diff, cwd=ROOT, check=True, capture_output=True, text=True)
            changed = [path for path in out.stdout.split("\0") if path]
            print("changed:", *changed, sep="\n  ")
        projects, jobs = select(ROOT, event, changed)
        output = f"projects={json.dumps(projects)}\njobs={json.dumps(jobs)}\n"
        print(output, end="")
        with open(os.environ["GITHUB_OUTPUT"], "a") as file:
            file.write(output)
    elif command == "verdict":
        offenders = verdict(os.environ["NEEDS"], os.environ["JOBS"])
        if offenders:
            sys.exit(f"not as selected: {', '.join(offenders)}")
        print("every selected job passed")
    else:
        sys.exit("usage: ci_select.py select|verdict")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) == 2 else "")
