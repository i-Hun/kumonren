"""Exercise the runner only; all operator decisions here are synthetic."""

import io
import json
import os
from datetime import datetime, timedelta
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


RUNNER = Path(__file__).with_name("run.py")
CASES = (
    "mattermost_direct", "mattermost_shared", "slack_direct", "slack_shared",
    "telegram_direct", "telegram_shared", "oidc_sign_in", "scim",
    "model_key_failover", "gitlab_mcp", "voice", "image", "video",
)
ALL_PASS = ("confirm", *("p" for _ in CASES))


class RunnerTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.checkout = Path(temp.name)
        self.git("init", "-q", "--object-format=sha1")
        self.file = self.checkout / "tracked.txt"
        self.file.write_text("fixture\n", encoding="utf-8")
        self.git("add", "tracked.txt")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.test",
                 "commit", "-qm", "Fixture")
        self.sha = self.git("rev-parse", "HEAD").strip()

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-C", str(self.checkout), *args], text=True,
            env={"PATH": os.environ.get("PATH", os.defpath),
                 "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull},
        )

    def cli(self, *args):
        return subprocess.run(
            [sys.executable, "-B", RUNNER, *args], cwd=self.checkout,
            capture_output=True, text=True, check=False,
        )

    def live(self, answers=(), *, tty=True, stderr_tty=True, sha=None):
        import run

        stdout, stderr, stdin = io.StringIO(), io.StringIO(), io.StringIO()
        answers = iter(answers)

        def enter(*args, **kwargs):
            answer = next(answers, EOFError())
            if isinstance(answer, BaseException):
                raise answer
            return answer

        with (patch.multiple(sys, stdin=stdin, stdout=stdout, stderr=stderr),
              patch.object(stdin, "isatty", return_value=tty),
              patch.object(stderr, "isatty", return_value=stderr_tty),
              patch.object(run, "getpass", side_effect=enter) as prompt):
            code = run.main(["--live", "--sha", self.sha if sha is None else sha],
                            checkout=self.checkout)
        return code, json.loads(stdout.getvalue()), stderr.getvalue(), prompt.call_count

    def assert_matrix(self, report, *statuses):
        self.assertEqual(report["checks"], [
            {"case": case, "status": status}
            for case, status in zip(CASES, statuses, strict=True)
        ])
        self.assertEqual(datetime.fromisoformat(report["timestamp"]).utcoffset(), timedelta(0))

    def assert_rejected(self, result, reason, prompts=0, *, checkout_available=True):
        code, report, _, count = result
        self.assertNotEqual(code, 0)
        self.assertEqual(report["evidence_mode"], "operator-observed")
        self.assertEqual(report["commit"], self.sha if checkout_available else None)
        self.assertEqual(report["authorization"], "unverified")
        self.assertEqual(report["reason"], reason)
        self.assert_matrix(report, *(["NOT_RUN"] * len(CASES)))
        self.assertEqual(count, prompts)

    def test_preflight_reports_all_cases_not_run(self):
        result = self.cli("--preflight")
        self.assertEqual(result.returncode, 1, result.stderr)
        report = json.loads(result.stdout)
        checkout = subprocess.check_output(
            ["git", "-C", str(RUNNER.parent), "rev-parse", "HEAD"], text=True,
        ).strip()
        self.assertEqual(report["commit"], checkout)
        self.assertEqual(report["evidence_mode"], "preflight")
        self.assertEqual(report["authorization"], "unverified")
        self.assert_matrix(report, *(["NOT_RUN"] * len(CASES)))

    def test_requires_explicit_opt_in_and_does_not_echo_unknown_arguments(self):
        for args in ((), ("--sha", self.sha), ("--live",), ("--liv", "secret-canary"),
                     ("--preflight", "--live", "--sha", self.sha)):
            with self.subTest(args=args):
                result = self.cli(*args)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, "")
                self.assertIn("Usage:", result.stderr)
                self.assertNotIn("secret-canary", result.stderr)

    def test_live_requires_terminal_input_and_prompts(self):
        self.assert_rejected(self.live(ALL_PASS, tty=False), "TTY_REQUIRED")
        self.assert_rejected(self.live(ALL_PASS, stderr_tty=False), "TTY_REQUIRED")

    def test_live_rejects_abbreviated_uppercase_malformed_and_wrong_sha(self):
        for sha in (self.sha[:12], "A" * 40, "secret-canary", self.sha + "\n"):
            with self.subTest(sha=sha):
                result = self.live(ALL_PASS, sha=sha)
                self.assert_rejected(result, "INVALID_SHA")
                self.assertNotIn("secret-canary", json.dumps(result[1]) + result[2])
        self.assert_rejected(self.live(ALL_PASS, sha="0" * 40), "SHA_MISMATCH")

    def test_live_rejects_unstaged_and_staged_tracked_changes(self):
        self.file.write_text("private-canary\n", encoding="utf-8")
        for stage in (False, True):
            with self.subTest(staged=stage):
                if stage:
                    self.git("add", "tracked.txt")
                result = self.live(ALL_PASS)
                self.assert_rejected(result, "DIRTY_CHECKOUT")
                for canary in ("tracked.txt", "private-canary"):
                    self.assertNotIn(canary, json.dumps(result[1]) + result[2])

    def test_live_rejects_dirty_checkout_with_redirected_worktree(self):
        with tempfile.TemporaryDirectory() as directory:
            pristine = Path(directory)
            (pristine / self.file.name).write_bytes(self.file.read_bytes())
            self.git("config", "core.worktree", str(pristine))
            self.file.write_text("changed\n", encoding="utf-8")
            self.assertEqual(self.git("status", "--porcelain=v1"), "")

            self.assert_rejected(self.live(), "DIRTY_CHECKOUT")

    @unittest.skipUnless(os.name == "posix", "requires POSIX executable bits")
    def test_live_rejects_executable_bit_change_with_filemode_disabled(self):
        self.git("config", "core.filemode", "false")
        self.file.chmod(self.file.stat().st_mode | 0o100)

        self.assert_rejected(self.live(), "DIRTY_CHECKOUT")

    def test_live_checks_linked_worktree(self):
        linked = self.checkout / "linked"
        self.git("worktree", "add", "--quiet", "--detach", str(linked), self.sha)
        self.checkout = linked
        self.assert_rejected(self.live(("decline",)), "SCOPE_DECLINED", prompts=1)

        (linked / self.file.name).write_text("changed\n", encoding="utf-8")
        self.assert_rejected(self.live(), "DIRTY_CHECKOUT")

    def test_live_does_not_discover_repo_above_checkout(self):
        self.checkout = self.checkout / "nested"
        self.checkout.mkdir()

        self.assert_rejected(self.live(), "CHECKOUT_UNAVAILABLE", checkout_available=False)

    def test_live_rejects_checkout_clean_only_with_replacement(self):
        self.file.write_text("replacement fixture\n", encoding="utf-8")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.test",
                 "commit", "-qam", "Replacement")
        replacement = self.git("rev-parse", "HEAD").strip()
        self.git("replace", self.sha, replacement)
        self.git("switch", "--quiet", "--detach", self.sha)
        self.assertEqual(self.git("status", "--porcelain=v1"), "")

        self.assert_rejected(self.live(), "DIRTY_CHECKOUT")

    def test_live_rejects_tracked_changes_hidden_from_status(self):
        self.git("update-index", "--assume-unchanged", "tracked.txt")
        self.file.write_text("changed\n", encoding="utf-8")
        self.assert_rejected(self.live(ALL_PASS), "UNSUPPORTED_CHECKOUT")

    def test_live_rejects_external_git_filters(self):
        self.git("config", "filter.synthetic.clean", "false")
        self.assert_rejected(self.live(ALL_PASS), "UNSUPPORTED_CHECKOUT")

    def test_live_requires_affirmative_scope_confirmation(self):
        self.assert_rejected(self.live(("decline",)), "SCOPE_DECLINED", prompts=1)
        self.assert_rejected(self.live(), "INPUT_ENDED", prompts=1)

    def test_all_observations_pass_with_untracked_files_present(self):
        (self.checkout / "local.json").touch()
        code, report, prompts, count = self.live(ALL_PASS)
        self.assertEqual(code, 0)
        self.assertEqual(report["commit"], self.sha)
        self.assertEqual(report["authorization"], "operator-confirmed")
        self.assertEqual(report["evidence_mode"], "operator-observed")
        self.assert_matrix(report, *(["PASS"] * len(CASES)))
        self.assertEqual(count, len(CASES) + 1)
        for case in CASES:
            self.assertIn(case, prompts)

    def test_fail_blocked_and_skipped_are_distinct_and_nonzero(self):
        for answer, status in (("f", "FAIL"), ("b", "BLOCKED_PERMISSION"), ("n", "NOT_RUN")):
            with self.subTest(status=status):
                code, report, _, _ = self.live(("confirm", answer, *ALL_PASS[2:]))
                self.assertNotEqual(code, 0)
                self.assert_matrix(report, status, *(["PASS"] * (len(CASES) - 1)))

    def test_eof_and_interrupt_leave_remaining_rows_not_run(self):
        for end in (EOFError(), KeyboardInterrupt()):
            with self.subTest(end=type(end).__name__):
                code, report, _, _ = self.live(("confirm", "p", end))
                self.assertNotEqual(code, 0)
                self.assertEqual(report["reason"], "INPUT_ENDED")
                self.assert_matrix(report, "PASS", *(["NOT_RUN"] * (len(CASES) - 1)))

    def test_invalid_answers_are_reprompted_without_reflecting_text(self):
        code, report, stderr, count = self.live((
            "confirm ", "secret-canary", "confirm", "P", "https://private.invalid", "p", "n",
        ))
        self.assertNotEqual(code, 0)
        self.assert_matrix(report, "PASS", *(["NOT_RUN"] * (len(CASES) - 1)))
        self.assertEqual(count, 8)
        for canary in ("secret-canary", "https://private.invalid"):
            self.assertNotIn(canary, json.dumps(report) + stderr)


if __name__ == "__main__":
    unittest.main()
