"""Exercise publication checks against isolated Git object graphs."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SCANNER = ROOT / "scripts/check_public_history.py"
OWNER = ("Oleg Nagornyy", "nagornyy.o@gmail.com")
OWNER_ALTERNATE = ("Oleg Nagornyy", "i.hun@ya.ru")
GITHUB = ("GitHub", "noreply@github.com")


class GitFixture(unittest.TestCase):
    def setUp(self):
        repo = tempfile.TemporaryDirectory(prefix=".public-history-", dir=ROOT)
        self.addCleanup(repo.cleanup)
        self.repo = repo.name
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.env.update(
            GIT_CONFIG_NOSYSTEM="1",
            GIT_CONFIG_GLOBAL=os.devnull,
            GIT_AUTHOR_DATE="2026-01-01T00:00:00Z",
            GIT_COMMITTER_DATE="2026-01-01T00:00:00Z",
        )
        self.git("init", "--quiet", "--template=", "--initial-branch=main")

    def git(self, *args, data=None, **env):
        return subprocess.run(
            ["git", *args], cwd=self.repo, env=self.env | env,
            input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True,
        ).stdout.strip().decode()

    def commit(self, *parents, paths=(), files=None, author=OWNER, committer=OWNER, message="Change"):
        self.git("read-tree", "--empty")
        entries = dict.fromkeys(paths, b"Claude Code integration\n")
        if files is not None:
            entries.update(files)
        for path, data in entries.items():
            blob = self.git("hash-object", "-w", "--stdin", data=data)
            self.git("update-index", "--add", "--cacheinfo", "100644", blob, path)
        tree = self.git("write-tree")
        return self.git(
            "commit-tree", tree, *(arg for parent in parents for arg in ("-p", parent)),
            data=message.encode(),
            GIT_AUTHOR_NAME=author[0], GIT_AUTHOR_EMAIL=author[1],
            GIT_COMMITTER_NAME=committer[0], GIT_COMMITTER_EMAIL=committer[1],
        )


class PublicHistoryTest(GitFixture):
    def scan(self, *args):
        return subprocess.run(
            [sys.executable, str(SCANNER), *args], cwd=self.repo, env=self.env,
            capture_output=True, text=True, check=False,
        )

    def passes(self, *args):
        result = self.scan(*args)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def rejects(self, diagnostic, *args):
        result = self.scan(*args)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(diagnostic, result.stderr)
        return result.stderr

    def test_clean_outgoing_commit(self):
        base = self.commit()
        head = self.commit(
            base, paths=("apps/engine/src/engine/comparison.gleam", "test/replay/success.jsonl",
                         "deploy/compose/reports/smoke-a.json", "src/references.ts"),
            message="Fix Claude Code integration\n\nCo-authored-by: Example Person <human@example.invalid>",
        )
        self.passes("--base", base, "--head", head)

    def test_rejects_wrong_author(self):
        base = self.commit()
        head = self.commit(base, author=("Oleg Nagornyy", "other@example.invalid"))
        self.rejects("author identity", "--base", base, "--head", head)

    def test_rejects_wrong_committer(self):
        base = self.commit()
        head = self.commit(base, committer=("oleg Nagornyy", OWNER[1]))
        self.rejects("committer identity", "--base", base, "--head", head)

    def test_accepts_alternate_owner_email(self):
        base = self.commit()
        head = self.commit(base, author=OWNER_ALTERNATE, committer=OWNER_ALTERNATE)
        self.passes("--base", base, "--head", head)
        merge = self.commit(base, head, author=("i-Hun", OWNER_ALTERNATE[1]), committer=GITHUB)
        self.passes("--base", base, "--head", merge)

    def test_rejects_other_name_on_ordinary_commit(self):
        base = self.commit()
        for email in (OWNER[1], OWNER_ALTERNATE[1]):
            with self.subTest(email=email):
                head = self.commit(base, author=("Web Author", email))
                self.rejects("author identity", "--base", base, "--head", head)

    def test_accepts_two_parent_github_merge(self):
        base = self.commit()
        topic = self.commit(base)
        head = self.commit(base, topic, author=("Web Author", OWNER[1]), committer=GITHUB)
        self.passes("--base", base, "--head", head)
        other_merge = self.commit(base, topic, message="Different merge")
        self.passes("--pull-request", "--base", other_merge, "--head", head)

    def test_github_merge_exception_uses_supplied_parent_count(self):
        base = self.commit()
        head = self.commit(base, self.commit(base), committer=GITHUB)
        # A valid merge object supplies metadata; the caller supplies the authoritative arity.
        code = ("import sys; from check_public_history import check_commit; "
                "check_commit(*sys.argv[1:], parent_count=1)")
        result = subprocess.run(
            [sys.executable, "-B", "-c", code, head, base], cwd=self.repo,
            env=self.env | {"PYTHONPATH": str(SCANNER.parent)}, capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("incorrect committer identity", result.stderr)

    def test_rejects_invalid_github_merges(self):
        base = self.commit()
        parents = (base, self.commit(base), self.commit(base, message="Other topic"))
        for count, overrides, diagnostic in (
            (2, {"author": (f"Web Author {OWNER[1]}", "other@example.invalid")}, "author identity"),
            (2, {"author": (OWNER[0], f"other+{OWNER[1]}")}, "author identity"),
            (2, {"committer": ("Other", GITHUB[1])}, "committer identity"),
            (2, {"committer": (GITHUB[0], "other@example.invalid")}, "committer identity"),
            (1, {}, "committer identity"),
            (3, {}, "committer identity"),
            (2, {"paths": ("docs/adr/private.md",)}, "internal path"),
            (2, {"message": "Merge\n\nCo-authored-by: Claude <bot@example.invalid>"}, "AI attribution"),
        ):
            with self.subTest(parents=count, overrides=overrides):
                head = self.commit(*parents[:count], **({"committer": GITHUB} | overrides))
                self.rejects(diagnostic, "--base", base, "--head", head)

    def test_rejects_attribution(self):
        base = self.commit()
        for message in (
            "Change\n\nCo-authored-by: Claude <bot@example.invalid>",
            "Change\n\nCO-AUTHORED-BY:\n Codex <bot@example.invalid>",
            "Change\n\nAi-assisted-by: Example Tool",
            "Change\n\nGenerated-with: GitHub Copilot",
            "Change\n\nPaired-with: ClaudeCode",
            "Change\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)",
        ):
            with self.subTest(message=message):
                head = self.commit(base, message=message)
                diagnostic = self.rejects("AI attribution", "--base", base, "--head", head)
                self.assertNotIn(message.splitlines()[-1], diagnostic)

    def test_rejects_outgoing_tree_paths_case_insensitively(self):
        base = self.commit()
        for path in (
            "DoCs/AdR/0001.md", "docs/ACCEPTANCE/log.txt", "docs/guide/Compare-Models.md",
            "somewhere/ROADMAP.MD", "somewhere/Vision.md", "somewhere/REFERENCES.rst",
            "nested/Comparison.txt", "nested/COMPARISON.tsv", "nested/ROADMAP.v2.YML",
            "docs/archives/notes.md", "reports/run.json", "docs/spec/milestone.md",
            "docs/specs/acceptance.md", "docs/internal-plans/task.md",
            ".private-repo", "scripts/i1_judge.py",
            "release/1.0.0/gates.yaml", "test/scenarios/compare_agents/results.csv",
            "test/scenarios/compare_reports/trials.py",
            "kumonren-ui/site/app/pages/replay.vue",
            "kumonren-ui/site/app/components/home/HomeReplay.vue",
            "kumonren-ui/site/server/api/decisions.get.ts",
        ):
            with self.subTest(path=path):
                head = self.commit(base, paths=(path,))
                diagnostic = self.rejects("internal path", "--base", base, "--head", head)
                self.assertNotIn(path, diagnostic)

    def test_rejects_intermediate_path_removed_before_head(self):
        base = self.commit()
        intermediate = self.commit(base, paths=("docs/adr/0001.md",))
        head = self.commit(intermediate, paths=("safe.md",))
        diagnostic = self.rejects("internal path", "--base", base, "--head", head)
        self.assertIn(intermediate, diagnostic)

    def test_rejects_inherited_internal_path_in_outgoing_tree(self):
        base = self.commit(paths=("docs/adr/0001.md",))
        head = self.commit(base, paths=("docs/adr/0001.md", "safe.md"))
        self.rejects("internal path", "--base", base, "--head", head)

    def test_unknown_ref_failure_does_not_echo_ref(self):
        head = self.commit()
        ref = "https://example.invalid/unknown-ref"
        diagnostic = self.rejects("could not verify history", "--base", ref, "--head", head)
        self.assertNotIn(ref, diagnostic)

    def test_missing_tree_fails_closed(self):
        base = self.commit()
        identity = f"{OWNER[0]} <{OWNER[1]}> 1767225600 +0000"
        head = self.git(
            "hash-object", "--literally", "-t", "commit", "-w", "--stdin",
            data=(f"tree {'0' * 40}\nparent {base}\nauthor {identity}\n"
                  f"committer {identity}\n\nChange\n").encode(),
        )
        self.rejects("could not verify history", "--base", base, "--head", head)

    def test_non_fast_forward_push_is_rejected(self):
        root = self.commit()
        base = self.commit(root, paths=("prior.md",))
        head = self.commit(root, paths=("new.md",))
        self.rejects("not an ancestor", "--base", base, "--head", head)

    def test_diverged_pull_request_checks_only_head_side(self):
        root = self.commit()
        base = self.commit(root, paths=("docs/adr/already-public.md",))
        head = self.commit(root, paths=("new.md",))
        self.passes("--pull-request", "--base", base, "--head", head)

    def test_rejects_unrelated_root_added_through_merge(self):
        base = self.commit()
        foreign = self.commit(paths=("unrelated.md",))
        head = self.commit(base, foreign)
        self.rejects("unrelated root", "--base", base, "--head", head)
        self.rejects("unrelated root", "--pull-request", "--base", base, "--head", head)

    def test_checks_merged_outgoing_commits(self):
        base = self.commit()
        left = self.commit(base, paths=("left.md",))
        right = self.commit(base, paths=("right.md",), message="Co-authored-by: Claude")
        head = self.commit(left, right)
        self.rejects("AI attribution", "--base", base, "--head", head)

    def test_destination_must_be_ancestor_even_if_public_base_is(self):
        base = self.commit()
        destination = self.commit(base, paths=("destination.md",))
        head = self.commit(base, paths=("head.md",))
        self.rejects("destination is not an ancestor",
                     "--base", base, "--destination", destination, "--head", head)

    def test_destination_does_not_exclude_commits_outside_public_base(self):
        base = self.commit()
        destination = self.commit(base, paths=("docs/adr/0001.md",))
        head = self.commit(destination, paths=("new.md",))
        self.rejects("internal path",
                     "--base", base, "--destination", destination, "--head", head)

    def test_full_history_requires_explicit_mode(self):
        head = self.commit()
        self.passes("--full-history", "--head", head)
        self.assertNotEqual(self.scan("--head", head).returncode, 0)

    def test_full_history_checks_root_even_when_head_is_clean(self):
        root = self.commit(message="Generated with Claude Code")
        head = self.commit(root)
        self.rejects("AI attribution", "--full-history", "--head", head)

    def test_replacement_objects_cannot_hide_original_commit(self):
        base = self.commit()
        bad = self.commit(base, paths=("docs/adr/0001.md",))
        good = self.commit(base, paths=("public.md",))
        self.git("replace", bad, good)
        self.rejects("internal path", "--base", base, "--head", bad)


class CheckedPushTest(GitFixture):
    CANONICAL = "https://github.com/i-Hun/kumonren.git"

    def setUp(self):
        super().setUp()
        self.public_root = self.commit(message="Initial public snapshot")
        self.base = self.commit(self.public_root, files={
            "scripts/check_public_history.py": SCANNER.read_bytes(),
        })
        self.git("config", "--local", "kumonren.publicRoot", self.public_root)
        self.git("remote", "add", "origin", self.CANONICAL)
        self.git("symbolic-ref", "HEAD", "refs/heads/topic")
        self.scratch = Path(self.repo, ".git")
        self.log = self.scratch / "transport.log"
        shim = self.scratch / "git"
        shim.write_text(f"#!{sys.executable}\n" + """\
import json
import os
import subprocess
import sys

args = sys.argv[1:]
command_index = 0
while args[command_index].startswith("--") or args[command_index] == "-c":
    command_index += 2 if args[command_index] == "-c" else 1
command = args[command_index]
real = os.environ["REAL_GIT"]
os.environ["GIT_ALLOW_PROTOCOL"] = ""
if command in ("fetch", "ls-remote", "push"):
    with open(os.environ["TRANSPORT_LOG"], "a") as log:
        print(json.dumps([command, *args[command_index + 1:]]), file=log)
    if command == "fetch":
        sys.exit(subprocess.run([real, "update-ref", "refs/remotes/origin/main",
                                 os.environ["PUBLIC_BASE"]]).returncode)
    if command == "ls-remote":
        if not os.environ["DESTINATION"]:
            sys.exit(2)
        print(os.environ["DESTINATION"] + "\\t" + args[-1])
    sys.exit(0)
if command == "rev-list" and "--max-parents=0" in args and "ROOT_LIST_STATUS" in os.environ:
    sys.exit(int(os.environ["ROOT_LIST_STATUS"]))
if command not in ("rev-parse", "symbolic-ref", "remote", "merge-base", "config",
                   "cat-file", "rev-list", "ls-tree", "worktree", "status"):
    sys.exit(99)
os.execv(real, [real, *args])
""")
        shim.chmod(0o755)

    def try_push(self, head=None, destination="", **env):
        if head is None:
            head = self.commit(self.base, files={
                f"scripts/{check}.py": b""
                for check in ("test_check_code", "test_ci_select", "test_tool_versions",
                              "test_check_public_history", "test_cli_bundle",
                              "test_compose_secrets", "test_release_artifacts",
                              "check_code", "link_check")
            })
        self.git("update-ref", "HEAD", head)
        return subprocess.run(
            ["sh", str(ROOT / "scripts/checked-push.sh")], cwd=self.repo,
            env=self.env | dict(
                PATH=f"{self.scratch}:{self.env['PATH']}", TMPDIR=str(self.scratch),
                REAL_GIT=shutil.which("git"), TRANSPORT_LOG=str(self.log),
                PUBLIC_BASE=self.base, DESTINATION=destination, GIT_ALLOW_PROTOCOL="",
            ) | env,
            capture_output=True, text=True, check=False,
        )

    def transport(self):
        if not self.log.exists():
            return []
        return [json.loads(line) for line in self.log.read_text().splitlines()]

    def rejects_before_transport(self):
        result = self.try_push()
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("approved public", result.stderr)
        self.assertEqual(self.transport(), [])

    def test_identical_fetch_and_push_to_archive_are_rejected(self):
        url = "https://github.com/example-owner/example-archive.git"
        self.git("remote", "set-url", "origin", url)
        self.rejects_before_transport()

    def test_pushurl_is_checked_separately_from_fetch(self):
        self.git("remote", "set-url", "--push", "origin", "https://example.invalid/wrong")
        self.rejects_before_transport()

    def test_fetch_rewrite_is_checked_even_with_public_pushurl(self):
        self.git("remote", "set-url", "--push", "origin", self.CANONICAL)
        self.git("config", "url.https://example.invalid/mirror.insteadOf", self.CANONICAL)
        self.rejects_before_transport()

    def test_push_rewrite_is_checked_even_with_public_fetch_url(self):
        self.git("config", "url.https://example.invalid/wrong.pushInsteadOf", self.CANONICAL)
        self.rejects_before_transport()

    def test_extra_push_destination_is_rejected(self):
        self.git("config", "--add", "remote.origin.pushurl", self.CANONICAL)
        self.git("config", "--add", "remote.origin.pushurl", "https://example.invalid/wrong")
        self.rejects_before_transport()

    def rejects_after_only_fetch(self, diagnostic, **env):
        self.log.unlink(missing_ok=True)
        result = self.try_push(**env)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(diagnostic, result.stderr)
        self.assertEqual([command[0] for command in self.transport()], ["fetch"])

    def test_public_root_must_be_configured_locally(self):
        self.git("config", "--local", "--unset", "kumonren.publicRoot")
        global_config = self.scratch / "global-config"
        self.git("config", "--file", str(global_config), "kumonren.publicRoot", self.public_root)
        self.rejects_after_only_fetch("kumonren.publicRoot", GIT_CONFIG_GLOBAL=str(global_config))

    def test_invalid_public_root_values_are_rejected(self):
        for value in ("A" * 40, "a" * 39, "a" * 41, self.public_root + "\n"):
            with self.subTest(value=value):
                self.git("config", "--local", "kumonren.publicRoot", value)
                self.rejects_after_only_fetch("kumonren.publicRoot")

    def test_multiple_configured_public_roots_are_rejected(self):
        self.git("config", "--local", "--add", "kumonren.publicRoot", self.public_root)
        self.rejects_after_only_fetch("kumonren.publicRoot")

    def test_different_public_root_is_rejected(self):
        other = self.commit(message="Other repository")
        self.git("config", "--local", "kumonren.publicRoot", other)
        self.rejects_after_only_fetch("pinned single root")

    def test_public_main_with_multiple_roots_is_rejected(self):
        other = self.commit(message="Other repository")
        self.base = self.commit(self.base, other)
        self.rejects_after_only_fetch("pinned single root")

    def test_missing_public_root_is_rejected(self):
        self.rejects_after_only_fetch("pinned single root", ROOT_LIST_STATUS="0")

    def test_public_root_lookup_failure_is_rejected(self):
        self.rejects_after_only_fetch("Could not verify", ROOT_LIST_STATUS="1")

    def test_effective_public_urls_push_exact_checked_sha(self):
        alias = "snapshot:canonical"
        self.git("remote", "set-url", "origin", alias)
        self.git("config", f"url.{self.CANONICAL}.insteadOf", alias)
        self.git("remote", "set-url", "--push", "origin", self.CANONICAL.removesuffix(".git"))
        result = self.try_push()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        commands = self.transport()
        self.assertEqual([command[0] for command in commands], ["fetch", "ls-remote", "push"])
        self.assertEqual(commands[-1][-2:], ["origin", self.git("rev-parse", "HEAD") + ":refs/heads/topic"])

    def test_existing_destination_does_not_hide_bad_intermediate_commit(self):
        intermediate = self.commit(self.base, paths=("Docs/AdR/example.md",))
        head = self.commit(intermediate, paths=("public.md",))
        result = self.try_push(head, destination=intermediate)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(f"{intermediate}: internal path", result.stderr)
        self.assertEqual([command[0] for command in self.transport()], ["fetch", "ls-remote"])


if __name__ == "__main__":
    unittest.main()
