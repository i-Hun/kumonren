#!/usr/bin/env python3
"""Collect a closed matrix of operator observations without calling services."""

from datetime import datetime, timezone
from getpass import GetPassWarning, getpass
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import warnings


USAGE = "Usage: python3 test/scenarios/live_integrations/run.py --preflight | --live --sha SHA"
SHA = re.compile(rb"[0-9a-f]{40}")
DECISIONS = {"p": "PASS", "f": "FAIL", "b": "BLOCKED_PERMISSION", "n": "NOT_RUN"}
RESULT_PROMPT = "Result [p=pass, f=fail, b=permission missing, n=not run]: "
SCOPE_PROMPT = (
    "Type confirm only if you personally verified the running Hub and engine artifacts "
    "for every deployment against this revision, and all actions use only authorized "
    "dedicated non-production accounts, private test resources, synthetic data, and "
    "approved cost. Otherwise type decline.\nScope [confirm/decline]: "
)


def direct(service):
    return (
        f"Link the dedicated test user to Kumonren in a private {service} bot chat. "
        "Send a unique harmless marker and verify the bot replies there. Send a follow-up "
        "asking it to recall the marker without restating it. Verify the correct marker "
        "comes back in the same private conversation."
    )


def shared(room, thread):
    return (
        f"Explicitly allow the {room} in Kumonren and use a linked test user. "
        f"{thread} Include a unique harmless marker and ask the bot to echo it. "
        "Verify its reply with the marker stays in that thread, with no corresponding "
        "reply in the user's DM or a neighboring thread."
    )


CASES = (
    ("mattermost_direct", direct("Mattermost")),
    ("mattermost_shared", shared(
        "private Mattermost test channel", "Mention the bot in a reply under an existing post."
    )),
    ("slack_direct", direct("Slack")),
    ("slack_shared", shared(
        "private Slack test channel", "Mention the bot in an existing message thread."
    )),
    ("telegram_direct", direct("Telegram")),
    ("telegram_shared", shared(
        "private Telegram test group",
        "Reply to an existing message and mention the bot in that reply; for a forum, "
        "do this inside the configured test topic. Verify the reply is attached to the "
        "mention in the same reply chain and, for a forum, in the same topic."
    )),
    ("oidc_sign_in",
     "From a fresh browser session, sign in through the dedicated OIDC issuer as a test "
     "user. Verify Kumonren admits the intended identity under the configured policy "
     "and allows that signed-in user to access authenticated Hub resources."),
    ("scim",
     "Provision a dedicated test user from the selected IdP (for example, an Entra test "
     "tenant). In Kumonren People, verify the active provisioned identity is the same "
     "person used by OIDC sign-in, not a duplicate. Deprovision the user at the IdP "
     "through SCIM; verify the corresponding person is disabled, the existing Hub session "
     "loses access, and a fresh OIDC sign-in to the Hub is denied."),
    ("model_key_failover",
     "Use two dedicated keys for the same configured model. Within the approved budget, "
     "send a synthetic Kumonren request and verify a reply. Check private gateway metadata "
     "for that same request: either the gateway tried the first key and the provider "
     "rejected it for a recoverable reason (such as a real rate limit or exhausted quota), "
     "or the gateway explicitly skipped the first key because of cooldown or exclusion "
     "from a real provider rejection. In either case, verify that the gateway routed this "
     "same request successfully through the second key for the same model. Ordinary "
     "rotation, an unrelated earlier rejection, or the answer alone is not a pass. "
     "Without this correlation, do not mark PASS. Do not enter or share raw gateway data."),
    ("gitlab_mcp",
     "Through the Kumonren agent's published GitLab MCP tools, read a known synthetic "
     "fixture in a disposable non-production project (no corporate hosts). Verify the "
     "content matches. Review and approve a specific harmless write in Kumonren, verify "
     "the tool completes it, then independently read the change back in GitLab and "
     "verify the expected content and target."),
    ("voice",
     "In an existing Kumonren conversation, click Talk with the agent and explicitly "
     "allow the microphone. Speak a synthetic phrase and pause. Verify the live "
     "transcript in the conversation and listen to the real spoken reply. Start another "
     "voice turn, click Stop while it is working and verify that turn stops. Click End "
     "the voice conversation and verify listening and playback cease. Do not record, "
     "retain or publish audio as scenario evidence."),
    ("image",
     "Ask Kumonren to use generate_image for one small synthetic image, such as a blue "
     "circle on white. Open the resulting conversation attachment and verify that the "
     "generated image renders and matches the request. Do not use an uploaded or stand-in image."),
    ("video",
     "Ask Kumonren to use generate_video for one short synthetic clip, such as a rolling "
     "blue ball on white. Open the resulting conversation attachment and verify the "
     "generated clip actually plays with the requested motion. Do not use an uploaded "
     "or stand-in clip."),
)


def git(checkout, *args):
    # Do not inherit credentials, alternate Git directories/indexes or Git config overrides.
    return subprocess.run(
        ["git", "--no-replace-objects", "--no-optional-locks",
         f"--git-dir={checkout / '.git'}", f"--work-tree={checkout}",
         "-c", "core.fsmonitor=false", "-c", "core.filemode=true", *args],
        cwd=checkout,
        env={"PATH": os.environ.get("PATH", os.defpath),
             "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
             "GIT_ATTR_NOSYSTEM": "1", "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""},
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        check=False,
    )


def head_at(checkout):
    top = git(checkout, "rev-parse", "--show-toplevel")
    if top.returncode != 0:
        return None
    root = Path(os.fsdecode(top.stdout.removesuffix(b"\n")))
    if not root.is_absolute() or root.resolve() != checkout:
        return None
    head = git(checkout, "rev-parse", "--verify", "HEAD^{commit}")
    value = head.stdout.removesuffix(b"\n")
    if head.returncode == 0 and SHA.fullmatch(value):
        return value.decode("ascii")
    return None


def live_gate(checkout, requested, commit):
    if not (sys.stdin.isatty() and sys.stderr.isatty()):
        return "TTY_REQUIRED"
    if not SHA.fullmatch(requested.encode("utf-8", errors="surrogatepass")):
        return "INVALID_SHA"
    if requested != commit:
        return "SHA_MISMATCH"

    # Status can execute clean filters. Reject them rather than running them.
    filters = git(checkout, "config", "--name-only", "--get-regexp", r"^filter\..*\.(clean|process)$")
    if filters.returncode == 0:
        return "UNSUPPORTED_CHECKOUT"
    if filters.returncode != 1:
        return "CHECKOUT_UNAVAILABLE"
    files = git(checkout, "ls-files", "-v", "--stage", "-z")
    if files.returncode != 0:
        return "CHECKOUT_UNAVAILABLE"
    # Refuse index flags that hide changes and do not enter submodule worktrees.
    if any(entry.startswith(b"S ") or entry[:1].islower() or entry[2:9] == b"160000 "
           for entry in files.stdout.split(b"\0")):
        return "UNSUPPORTED_CHECKOUT"
    status = git(checkout, "status", "--porcelain=v1", "--untracked-files=no")
    if status.returncode != 0:
        return "CHECKOUT_UNAVAILABLE"
    if status.stdout:
        return "DIRTY_CHECKOUT"
    return None


def choose(prompt, choices):
    while True:
        # If input cannot be hidden, getpass must not fall back to echoed input.
        with warnings.catch_warnings(action="error", category=GetPassWarning):
            answer = getpass(prompt, stream=sys.stderr)
        if answer in choices:
            return answer
        print("Invalid choice. Use one of the displayed options.", file=sys.stderr)


def main(argv=None, *, checkout=Path(__file__).resolve().parents[3]):
    match sys.argv[1:] if argv is None else argv:
        case ["--preflight"]:
            requested = None
        case ["--live", "--sha", requested]:
            pass
        case _:
            print(USAGE, file=sys.stderr)
            return 2

    checks = [{"case": case, "status": "NOT_RUN"} for case, _ in CASES]
    commit, authorization = None, "unverified"
    try:
        checkout = Path(checkout).resolve()
        commit = head_at(checkout)
        if commit is None:
            reason = "CHECKOUT_UNAVAILABLE"
        elif requested is None:
            reason = "PREFLIGHT"
            print("Preflight runs no product checks and verifies no authorization.", file=sys.stderr)
        elif (reason := live_gate(checkout, requested, commit)) is None:
            print(f"Revision: {commit}. Record only observations made in the scoped apps. "
                  "Do not enter credentials or evidence text.", file=sys.stderr)
            if choose(SCOPE_PROMPT, ("confirm", "decline")) == "decline":
                reason = "SCOPE_DECLINED"
            else:
                authorization = "operator-confirmed"
                for row, (_, instruction) in zip(checks, CASES, strict=True):
                    print(f"\n{row['case']}: {instruction}", file=sys.stderr)
                    row["status"] = DECISIONS[choose(RESULT_PROMPT, DECISIONS)]
                reason = "MATRIX_RECORDED"
    except (EOFError, KeyboardInterrupt, GetPassWarning):
        reason = "INPUT_ENDED"
    except OSError:
        reason = "CHECKOUT_UNAVAILABLE" if authorization == "unverified" else "INPUT_ENDED"

    if reason not in ("PREFLIGHT", "MATRIX_RECORDED"):
        print(f"\nScenario stopped: {reason}.", file=sys.stderr)
    print(json.dumps({
        "timestamp": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "commit": commit,
        "evidence_mode": "preflight" if requested is None else "operator-observed",
        "authorization": authorization,
        "reason": reason,
        "checks": checks,
    }, indent=2))
    return int(reason != "MATRIX_RECORDED" or any(row["status"] != "PASS" for row in checks))


if __name__ == "__main__":
    raise SystemExit(main())
