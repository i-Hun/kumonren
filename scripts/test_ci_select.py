#!/usr/bin/env python3
"""The selection of CI jobs must never leave out what a change can break."""

import json
import os
import re
import unittest
from pathlib import Path

from ci_select import JOBS, everything, projects_of, select, verdict

ROOT = Path(__file__).resolve().parent.parent
IMAGE_JOBS = {"compose", "ui-e2e", "scenario", "mcp-hub", "sign-in"}


def chosen(*changed):
    projects, jobs = select(ROOT, "pull_request", list(changed))
    return set(projects), set(jobs)


class SelectTest(unittest.TestCase):
    def assert_everything(self, result):
        self.assertEqual(result, (set(projects_of(ROOT)), set(JOBS)))

    def test_turn_signal_browser_check_runs_with_the_scenario(self):
        path = "test/scenarios/turn_signals/copies.py"
        self.assertEqual(chosen(path), (set(), {"scenario"}))
        self.assert_everything(chosen(path, "test/scenarios/unknown/run.py"))

    def test_a_leaf_application_selects_itself_and_its_image_jobs(self):
        self.assertEqual(
            chosen("apps/launcher/src/launcher.gleam"),
            ({"apps/launcher"}, {"gleam", "compose", "ui-e2e", "kind"}),
        )

    def test_kind_follows_cluster_inputs_not_every_application_image(self):
        self.assertEqual(chosen("apps/hub/src/hub.gleam"), ({"apps/hub"}, IMAGE_JOBS | {"gleam"}))
        self.assertNotIn("kind", chosen("apps/engine/src/engine.gleam")[1])
        for path in (
            "apps/engine/src/engine/launcher.gleam",
            "apps/hub/src/hub/sandbox_runtime.gleam",
            "packages/sessions/src/sessions/sandbox_operation/handler.gleam",
            "packages/sandbox/src/sandbox.gleam",
            "packages/protobuf/gleam.toml",
            "deploy/sandbox/run-command.sh",
        ):
            with self.subTest(path):
                self.assertIn("kind", chosen(path)[1])

    def test_migrations_select_the_owner_consumers_and_hub(self):
        sql = "migrations/0105_sessions__turn_notifications.sql"
        self.assertEqual(chosen(sql), ({"packages/sessions", "apps/hub"}, {"gleam"} | IMAGE_JOBS))
        self.assertEqual(chosen("migrations/0003_usage.sql")[0],
                         {"packages/usage", "packages/models", "apps/hub"})
        projects, jobs = chosen("migrations/0002_audit.sql", sql, "deploy/kind/up.sh")
        self.assertLessEqual({"packages/audit", "packages/jobs", "packages/sessions", "apps/hub"}, projects)
        self.assertIn("queue-nodes", jobs)
        self.assertIn("kind", jobs)
        self.assertNotIn("packages/protobuf", projects)
        for path in ("0106_missing__table.sql", "0106_sessions__.sql", "0106_sessions__x__y.sql",
                     "0106_sessions.sql.bak", "sessions.sql", "nested/0106_sessions.sql"):
            with self.subTest(path):
                self.assert_everything(chosen(sql, "migrations/" + path))
        self.assertEqual(select(ROOT, "push", [sql]), everything(ROOT))

    def test_a_shared_package_selects_its_dependents(self):
        projects, jobs = chosen("packages/storage/src/storage.gleam")
        self.assertLessEqual({"packages/storage", "packages/jobs", "apps/hub"}, projects)
        self.assertNotIn("packages/protobuf", projects)
        self.assertEqual(jobs, {"gleam", "queue-nodes"} | IMAGE_JOBS)

    def test_a_dependent_of_a_dependent_is_selected(self):
        # hub and launcher use protobuf only through mcp_hub and sandbox.
        graph = projects_of(ROOT)
        self.assertNotIn("packages/protobuf", graph["apps/launcher"])
        projects = chosen("packages/protobuf/gleam.toml")[0]
        self.assertLessEqual({"packages/sandbox", "apps/hub", "apps/launcher"}, projects)

    def test_a_dev_dependency_selects_its_dependents(self):
        projects, jobs = chosen("packages/audit/src/audit.gleam")
        self.assertIn("packages/jobs", projects)
        self.assertIn("queue-nodes", jobs)
        self.assertIn("packages/registry", chosen("packages/rights/src/rights.gleam")[0])

    def test_no_path_entry_of_a_manifest_is_left_out(self):
        for project, needs in projects_of(ROOT).items():
            with self.subTest(project):
                text = (ROOT / project / "gleam.toml").read_text()
                named = re.findall(r'\bpath\s*=\s*"([^"]+)"', text)
                self.assertEqual(needs, {os.path.normpath(f"{project}/{p}") for p in named})

    def test_documentation_selects_nothing(self):
        self.assertEqual(
            chosen("README.md", "docs/ARCHITECTURE.md", "prototypes/a/b.erl", "LICENSE", "NOTICE"),
            (set(), set()),
        )

    def test_the_install_guide_selects_the_jobs_that_run_its_commands(self):
        self.assertEqual(chosen("docs/guide/install.md"), (set(), {"compose", "kind"}))
        self.assertEqual(chosen("docs/guide/operator.md", "docs/guide/person.md"), (set(), set()))

    def test_browser_guide_is_a_sandbox_image_input(self):
        guide = "docs/guide/browser.md"
        self.assertEqual(chosen(guide), (set(), {"compose", "kind"}))
        hub = "apps/hub/src/hub.gleam"
        projects, jobs = chosen(hub)
        self.assertEqual(chosen(guide, hub), (projects, jobs | {"kind"}))

    def test_documents_guide_is_a_sandbox_image_input(self):
        self.assertEqual(chosen("docs/guide/documents.md"), (set(), {"compose", "kind"}))

    def test_shared_and_unknown_paths_select_everything(self):
        for path in (
            "migrations/0001_a.sql",
            "packages/deleted/src/deleted.gleam",
            "apps/stray.txt",
            "something/new",
            ".github/workflows/ci.yml",
            "docs/openapi.yaml",
            "test/scenarios/new/run.py",
        ):
            with self.subTest(path):
                self.assert_everything(chosen(path))

    def test_a_push_selects_everything(self):
        projects, jobs = select(ROOT, "push", [])
        self.assert_everything((set(projects), set(jobs)))
        self.assertEqual(everything(ROOT), (projects, jobs))

    def test_the_web_ui_selects_its_own_jobs(self):
        self.assertEqual(chosen("kumonren-ui/package.json"), (set(), {"ui", "ui-e2e"}))

    def test_the_api_description_selects_the_ui_and_the_tests_of_the_hub(self):
        self.assertEqual(
            chosen("docs/openapi.json"), ({"apps/cli", "apps/hub"}, {"gleam", "ui"})
        )

    def test_replay_examples_select_the_tests_of_the_hub(self):
        self.assertEqual(chosen("test/replay/a.jsonl"), ({"apps/hub"}, {"gleam"}))

    def test_the_chart_selects_the_cluster_and_sign_in(self):
        self.assertEqual(chosen("deploy/helm/kumonren/Chart.yaml"), (set(), {"kind", "sign-in"}))

    def test_other_deploy_files(self):
        compose = {"compose", "ui-e2e", "scenario", "sign-in", "mcp-hub"}
        self.assertEqual(chosen("deploy/kind/up.sh"), (set(), {"kind"}))
        self.assertEqual(chosen("deploy/admission/a.yaml"), (set(), {"kind"}))
        self.assertEqual(chosen("deploy/compose/up.sh"), (set(), compose))
        self.assertEqual(chosen("deploy/app.Dockerfile"), (set(), compose | {"kind"}))

    def test_scenarios(self):
        for directory, job in (
            ("advisor", {"scenario"}),
            ("compare_reports", {"scenario"}),
            ("load", {"scenario"}),
            ("sign_in", {"sign-in", "kind"}),
            ("mcp_hub", {"mcp-hub"}),
            ("mcp_work", {"compose"}),
            ("mcp_server", {"compose"}),
            ("queue_nodes", {"queue-nodes"}),
        ):
            self.assertEqual(chosen(f"test/scenarios/{directory}/run.py"), (set(), job))
        self.assertEqual(chosen("test/scenarios/memory_recall/run.py"), (set(), set()))

    def test_every_file_a_gleam_test_reads_selects_its_project(self):
        literals = []
        for project in projects_of(ROOT):
            for directory in ("src", "test", "dev"):
                for source in (ROOT / project / directory).rglob("*.gleam"):
                    found = re.findall(r'"/?\.\./\.\./([^"]*)"', source.read_text())
                    literals += [(project, path) for path in found]
        self.assertTrue(literals)
        for project, path in literals:
            # A literal ending in "/" is a prefix: take a file under it.
            changed = path + "a.json" if path.endswith("/") else path
            with self.subTest(project=project, path=changed):
                self.assertIn(project, chosen(changed)[0])


class WorkflowTest(unittest.TestCase):
    def test_the_workflow_and_the_script_know_the_same_jobs(self):
        text = (ROOT / ".github/workflows/ci.yml").read_text().split("\njobs:\n")[1]
        ids = set(re.findall(r"^  ([\w-]+):$", text, re.M))
        self.assertEqual(ids - {"rules", "ci"}, set(JOBS))
        final = re.split(r"^  ci:$", text, flags=re.M)[1]
        needs = re.search(r"^    needs: \[([^\]]*)\]$", final, re.M).group(1)
        self.assertEqual({n.strip() for n in needs.split(",")}, set(JOBS) | {"rules"})


    def test_a_scenario_selects_every_job_that_runs_it(self):
        text = (ROOT / ".github/workflows/ci.yml").read_text().split("\njobs:\n")[1]
        used = []
        for job, steps in re.findall(r"^  ([\w-]+):\n((?:    .*\n|\n)+)", text, re.M):
            # A job also runs what the scripts of deploy/ beside its own call.
            scripts = [ROOT / name for name in re.findall(r"deploy/[\w/.-]+\.sh", steps)]
            for body in (steps, *(script.read_text() for script in scripts)):
                used += [(job, name) for name in re.findall(r"test/scenarios/(\w+)/", body)]
        self.assertIn(("kind", "sign_in"), used)
        self.assertIn(("compose", "mcp_work"), used)
        for job, name in used:
            with self.subTest(job=job, scenario=name):
                self.assertIn(job, chosen(f"test/scenarios/{name}/run.py")[1])

    def test_final_build_stops_on_failure(self):
        import subprocess

        result = subprocess.run(["/bin/sh", "scripts/final-build.sh"], cwd=ROOT, env={"PATH": ""}, capture_output=True)
        self.assertIn(b"gleam", result.stderr)
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn(b"pnpm", result.stderr)

    def test_one_cluster_runs_install_and_restore(self):
        text = (ROOT / ".github/workflows/ci.yml").read_text()
        kind = text.split("\n  kind:\n")[1].split("\n  ci:\n")[0]
        self.assertEqual(re.findall(r"kubernetes: \[(.*)\]", kind), ['"1.32.1"'])
        self.assertNotIn("if: matrix.kubernetes", kind)
        for script in ("restore-drill", "guide"):
            self.assertIn(f"run: deploy/kind/{script}.sh", kind)

    def test_kind_starts_after_every_other_job(self):
        text = (ROOT / ".github/workflows/ci.yml").read_text()
        kind = re.split(r"^  kind:$", text, flags=re.M)[1]
        needs = re.search(r"^    needs: \[([^\]]*)\]$", kind, re.M).group(1)
        self.assertEqual({n.strip() for n in needs.split(",")}, set(JOBS) - {"kind"} | {"rules"})
        self.assertRegex(kind, r"\n    if: \$\{\{ !failure\(\) && !cancelled\(\) && contains\(")

    def test_only_a_run_of_a_pull_request_is_cancelled(self):
        text = (ROOT / ".github/workflows/ci.yml").read_text()
        self.assertIn("\n  cancel-in-progress: ${{ github.event_name == 'pull_request' }}\n", text)


    def test_the_final_job_runs_after_a_failure_and_not_in_a_cancelled_run(self):
        text = (ROOT / ".github/workflows/ci.yml").read_text()
        final = re.split(r"^  ci:$", text, flags=re.M)[1]
        self.assertIn("\n    if: ${{ !cancelled() }}\n", final)


class VerdictTest(unittest.TestCase):
    def offenders(self, selected=("ui",), **results):
        needs = {"rules": "success", "ui": "success", "kind": "skipped"} | results
        text = json.dumps({job: {"result": result} for job, result in needs.items()})
        return verdict(text, json.dumps(list(selected)))

    def test_all_good(self):
        self.assertEqual(self.offenders(), [])
        self.assertEqual(self.offenders((), ui="skipped"), [])

    def test_a_selected_job_must_succeed(self):
        for result in ("failure", "cancelled", "skipped"):
            with self.subTest(result):
                self.assertEqual(self.offenders(ui=result), ["ui"])

    def test_an_unselected_job_must_be_skipped(self):
        self.assertEqual(self.offenders(kind="failure"), ["kind"])

    def test_rules_must_succeed(self):
        self.assertEqual(self.offenders(rules="failure"), ["rules"])

    def test_a_selected_job_must_be_needed(self):
        self.assertEqual(self.offenders(("ui", "compose")), ["compose"])

    def test_unreadable_input_fails(self):
        good = json.dumps({"rules": {"result": "success"}})
        for needs, jobs in ((good, ""), (good, "x"), (good, "{}"), ("", "[]"), ("{}", "[]")):
            with self.subTest(needs=needs, jobs=jobs):
                self.assertTrue(verdict(needs, jobs))


if __name__ == "__main__":
    unittest.main()
