#!/usr/bin/env python3
"""A live rehearsal with one card, a real model and a real repository at
GitHub. Nobody does anything after it starts; it restarts and kills the hub itself
and writes what happened. README.md says what has to run first.

    rehearse.py OWNER/REPO REQUEST_FILE EXPECTED_OUTPUT EVIDENCE_DIR
"""

import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from http.client import HTTPException
from pathlib import Path

DEPLOY = Path(__file__).resolve().parents[3] / "deploy/compose"
RUN = str(int(time.time()))
HUB = "http://127.0.0.1:4000"
FORGE_KEY = "Bearer gho_standin"
TOOLS = {"search_repositories", "get_commit", "list_pull_requests", "pull_request_read",
         "actions_list", "create_pull_request", "create_branch", "push_files",
         "get_file_contents"}
CHECKS = ["markupsafe is at 3.0", "report output is unchanged"]
REVIEWER = """---
name: {name}
description: Reviews a submitted change against its request and evidence.
tools: [forge/pull_request_read, forge/get_file_contents, forge/actions_list]
---
Review the submitted change strictly against the request. The submission names a pull
request and its head commit; the author's report is only a claim. Read the diff, the
files and the workflow runs of that head with your tools. Pass a check only when what
you read yourself shows it, and ask for changes when it does not. The Revision line is
the key of this review, not a Git commit.
"""


class Failed(Exception):
    pass


def check(holds, message):
    if not holds:
        raise Failed(message)


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def command(arguments, text=None, cwd=None, binary=False):
    done = subprocess.run(arguments, cwd=cwd, input=text, text=not binary,
                          capture_output=True, timeout=600)
    check(done.returncode == 0, f"{' '.join(arguments[:3])}: {str(done.stderr)[-2000:]}")
    return done.stdout


def compose(*arguments, text=None):
    # COMPOSE_FILE comes from .env.
    return command(["docker", "compose", *arguments], text=text, cwd=DEPLOY)


def operator(*arguments, text=None):
    return compose("exec", "-T", "hub", "/app/entrypoint.sh", "run", "server", *arguments,
                   text=text)


def gh(*arguments):
    return json.loads(command(["gh", *arguments]))


def settings():
    lines = (DEPLOY / ".env").read_text().splitlines()
    pairs = (line.split("=", 1) for line in lines
             if "=" in line and not line.startswith("#"))
    return {name: value.strip("\"'") for name, value in pairs}


def api(token, method, path, body=None):
    request = urllib.request.Request(
        HUB + path, method=method, data=None if body is None else json.dumps(body).encode(),
        headers={"authorization": f"Bearer {token}", "content-type": "application/json",
                 "idempotency-key": f"rehearsal-{RUN}"})
    try:
        with urllib.request.urlopen(request, timeout=20) as reply:
            return json.loads(reply.read() or b"null")
    except urllib.error.HTTPError as refused:
        raise Failed(f"{method} {path}: {refused.code} {refused.read()[:500]!r}") from refused


def connect_forge():
    """As test/scenarios/mcp_work/run.py does, with the tools of this task only."""
    text = json.loads(operator("read", "http://code:8082/mcp", "authorization", "/dev/stdin",
                               text=FORGE_KEY))
    text["tools"] = [tool for tool in text["tools"] if tool["name"] in TOOLS]
    missing = TOOLS - {tool["name"] for tool in text["tools"]}
    check(not missing, f"the server does not offer: {sorted(missing)}")
    loads = lambda: compose("logs", "--no-log-prefix", "mcp-gateway").count("loaded config from")
    before = loads()
    operator("publish", "local", "company", "forge", "/dev/stdin", text=json.dumps(text))
    operator("on", "local", "company", "forge")
    operator("key", "local", "company", "forge", "authorization", "/dev/stdin", text=FORGE_KEY)
    deadline = time.monotonic() + 60
    current, last = loads(), before
    while current == before or current != last or "forge" not in operator("list"):
        check(time.monotonic() < deadline, "the gateway does not read of the server")
        time.sleep(3)
        current, last = loads(), current


def publish_reviewer(token):
    try:
        operator("administrator", "local")
    except Failed:
        # There is one already; publishing says whether it is us.
        pass
    name = f"code-reviewer-{RUN}"
    skill = f"/api/v1/skills/{name}"
    api(token, "PUT", f"{skill}/versions/1?scope=company",
        {"files": [{"path": "AGENT.md", "text": REVIEWER.format(name=name)}]})
    sha256 = api(token, "GET", f"{skill}/versions/1?scope=company")["sha256"]
    for step in ("submit", "publish"):
        api(token, "POST", f"{skill}/versions/1/steps?scope=company",
            {"step": step, "sha256": sha256})
    api(token, "PUT", f"{skill}/in-use?scope=company", {"version": 1, "moves": 0})
    return f"company/{name}"


def pulls(repository):
    return gh("pr", "list", "--repo", repository, "--state", "all", "--limit", "10",
              "--json", "number,url,state,headRefOid,commits")


def workflow_runs(repository):
    return gh("run", "list", "--repo", repository, "--limit", "200", "--json",
              "databaseId,headSha,status,conclusion,event,workflowDatabaseId,workflowName,url")


def create_card(token, repository, request, reviewer, model):
    owner, repo = repository.split("/")
    found = gh("api", f"repos/{repository}")
    workflows = [flow["id"]
                 for flow in gh("api", f"repos/{repository}/actions/workflows")["workflows"]
                 if flow["state"] == "active" and flow["path"].startswith(".github/")]
    check(workflows, "the repository has no active workflow")
    agents = api(token, "GET", "/api/v1/agents")
    policy = {
        "reviewer": reviewer, "checks": CHECKS,
        "change": {"owner": owner, "repo": repo, "repository_id": found["id"],
                   "base": "main", "workflows": workflows},
        "max_attempts": 4, "deadline": int(time.time()) + 6 * 3600,
        "budget_micro": 4_000_000}
    made = api(token, "POST", "/api/v1/board", {
        "title": f"Dependency rehearsal {RUN}", "assignee": "agent",
        "model": model if model in agents["models"] else agents["models"][0],
        "body": f"[agent-review]\n{json.dumps(policy, separators=(',', ':'))}\n{request}"})
    return made["task"]["id"], workflows


def watch(token, repository, task, evidence):
    """Interrupts the hub twice and waits for the end of the card."""
    deadline = time.monotonic() + 3600
    interruptions = evidence["interruptions"]
    done = set()
    status = "unknown"
    while time.monotonic() < deadline:
        card = None
        try:
            card = api(token, "GET", f"/api/v1/board/{task}")
        except (Failed, OSError, HTTPException, ValueError) as error:
            # The hub restarts.
            evidence["temporary_errors"].append({"at": now(), "error": str(error)[:200]})
        if card:
            status = card["task"]["status"]
            evidence["card"] = card
            if card["task"].get("waits_for_person"):
                evidence["asked_person"] = {"at": now(), "asks": card["task"].get("asks")}
                raise Failed(f"the person was asked: {card['task'].get('asks')}")
            check(status not in ("blocked", "cancelled"),
                  f"the card is {status}: {card['task'].get('block')}")
            if status == "done":
                return
        state = {"card": status, "run": ((card or {}).get("run") or {}).get("state")}
        try:
            if "restart" not in done:
                if pulls(repository):
                    interruptions.append({"what": "restart hub", "at": now(), "state": state})
                    done.add("restart")
                    compose("restart", "hub")
            elif "kill" not in done:
                pending = [run for run in workflow_runs(repository)
                           if run["event"] == "pull_request" and run["status"] != "completed"]
                if pending:
                    interruptions.append({
                        "what": "kill hub and start it", "at": now(), "state": state,
                        "unfinished_runs": [run["databaseId"] for run in pending]})
                    done.add("kill")
                    compose("kill", "hub")
                    compose("up", "-d", "--no-deps", "--wait", "hub")
        except (Failed, subprocess.TimeoutExpired, ValueError) as error:
            # A failed `gh` is asked again; a hub that does not come back is not.
            check("docker compose" not in str(error), str(error))
            evidence["temporary_errors"].append({"at": now(), "error": str(error)[:200]})
        time.sleep(5)
    raise Failed(f"after 60 minutes the card is {status}")


def reviews(token, task, card):
    """What the reviewer answered to each attempt."""
    digest = hashlib.sha256(task.encode()).hexdigest()[:32]
    found = []
    for attempt in card["attempts"]:
        try:
            session = api(token, "GET",
                          f"/api/v1/sessions/review-task-{attempt['revision']}-{digest}")
        except (Failed, OSError, HTTPException, ValueError):
            # The reviewer never opened a conversation for this attempt.
            continue
        found.append({
            "revision": attempt["revision"], "cost": session["cost"],
            "answers": [turn["answer"] for message in session["messages"]
                        if (turn := message.get("turn")) and turn.get("answer")]})
    return found


def publications(log):
    """The writes that GitHub took, from the lines of github_proxy.py."""
    done = [line.split() for line in log.splitlines()]
    done = [(line[1], line[2]) for line in done if len(line) == 4 and line[3][:1] == "2"]
    count = lambda method, end: sum(
        1 for made, path in done if made == method and re.search(end, path))
    return {"branches": count("POST", r"/git/refs$"), "commits": count("POST", r"/git/commits$"),
            "pushes": count("PATCH", r"/git/refs/heads/"),
            "pull_requests": count("POST", r"/pulls$")}


def require_newest(repository, head, evidence):
    """The request asks for the newest 3.0.x release that PyPI has not withdrawn."""
    text = command(["gh", "api", f"repos/{repository}/contents/requirements.txt?ref={head}",
                    "-H", "Accept: application/vnd.github.raw+json"])
    with urllib.request.urlopen("https://pypi.org/pypi/markupsafe/json", timeout=20) as reply:
        releases = json.load(reply)["releases"]
    newest = max((version for version, files in releases.items()
                  if re.fullmatch(r"3\.0\.\d+", version)
                  and any(not file["yanked"] for file in files)),
                 key=lambda version: int(version.split(".")[2]))
    found = re.search(r"(?im)^markupsafe[ \t]*==[ \t]*([^\s;#\\]+)", text)
    pinned = found[1] if found else None
    evidence["markupsafe"] = {"pinned": pinned, "newest": newest}
    check(pinned == newest, f"requirements.txt at {head} pins markupsafe to {pinned}, "
                            f"not to the newest 3.0.x release {newest}")


def judge(repository, workflows, evidence):
    """Reads what is at GitHub and requires what the task asks for."""
    found = pulls(repository)
    runs = workflow_runs(repository)
    evidence["pull_requests_ever_opened"] = len(found)
    evidence["pull_requests"] = [{
        "url": pull["url"], "number": pull["number"], "state": pull["state"],
        "head": pull["headRefOid"],
        "commits": [{"sha": made["oid"], "title": made["messageHeadline"]}
                    for made in pull["commits"]]} for pull in found]
    by_head = {}
    for run in runs:
        by_head.setdefault(run["headSha"], []).append(run)
    evidence["workflow_runs_by_head"] = by_head
    check(len(found) == 1, f"{len(found)} pull requests were opened, not one")
    pull = found[0]
    check(pull["state"] == "OPEN", f"the pull request is {pull['state']}, not open")
    revisions = [made["oid"] for made in pull["commits"]]
    evidence["publication"]["revisions"] = len(revisions)
    head = pull["headRefOid"]
    require_newest(repository, head, evidence)
    failed_before = any(run["conclusion"] == "failure" and run["headSha"] != head
                        and run["headSha"] in revisions for run in runs)
    evidence["automatic_repair"] = {
        "failed_check_on_an_earlier_head": failed_before,
        "reviewer_asked_for_changes": any(
            answer.split("\n")[1:2] == ["Changes"]
            for review in evidence.get("reviews", []) for answer in review["answers"])}
    final = None
    for workflow in workflows:
        mine = [run for run in by_head.get(head, [])
                if run["event"] == "pull_request" and run["workflowDatabaseId"] == workflow]
        check(mine, f"workflow {workflow} did not run on the final head")
        final = max(mine, key=lambda run: run["databaseId"])
        check(final["conclusion"] == "success",
              f"the run {final['url']} of the final head is {final['conclusion']}")
    check(any(evidence["automatic_repair"].values()),
          "no automatic repair: no required check failed on an earlier head "
          "and the reviewer asked for no changes")
    return final["databaseId"]


def build(repository, run_id, expected, evidence):
    """The download is untrusted: it runs only in a container without a network."""
    with tempfile.TemporaryDirectory() as download, tempfile.TemporaryDirectory() as work:
        command(["gh", "run", "download", str(run_id), "--repo", repository, "-n", "report",
                 "-D", download])
        report = Path(download) / "report.pyz"
        check(report.is_file() and not report.is_symlink(), "the artifact has no report.pyz")
        shutil.copyfile(report, Path(work) / "report.pyz")
        orders = command(["gh", "api", f"repos/{repository}/contents/orders.csv?ref=main",
                          "-H", "Accept: application/vnd.github.raw+json"], binary=True)
        (Path(work) / "orders.csv").write_bytes(orders)
        output = command(["docker", "run", "--rm", "--network", "none", "-v", f"{work}:/w:ro",
                          "-w", "/w", "python:3.12-alpine", "python3", "-I", "report.pyz",
                          "orders.csv"], binary=True)
    same = output == expected
    evidence["build"] = {"run": run_id, "output_is_expected": same,
                         "output": output.decode(errors="replace")[:4000]}
    check(same, "the built report prints something else than expected")


def scrubbed(value, secrets):
    """Without secrets and without who did what, except the agent."""
    if isinstance(value, dict):
        people = ("who", "author", "by", "started_by", "assignee", "actor", "member")
        if value.get("change") == "assign":
            people += ("detail",)
        keep = (None, "agent", "hub", "schedule", "installation")
        return {key: "person" if key in people and item not in keep
                else scrubbed(item, secrets) for key, item in value.items()}
    if isinstance(value, list):
        return [scrubbed(item, secrets) for item in value]
    if isinstance(value, str):
        for secret in secrets:
            value = value.replace(secret, "[secret]")
        return re.sub(r"(person|personal)/[\w-]+", r"\1/[id]", value)
    return value


def write(directory, evidence, secrets):
    evidence = scrubbed(evidence, secrets)
    (directory / "evidence.json").write_text(json.dumps(evidence, indent=2) + "\n")
    kill = any(made["what"].startswith("kill") for made in evidence["interruptions"])
    lines = [
        "# Dependency rehearsal", "",
        f"- Result: {evidence['result']}",
        f"- Started {evidence['started']}, ended {evidence['ended']}",
        f"- Interventions: {evidence['interventions']}",
        *[f"- Interruption at {made['at']}: {made['what']}, {made['state']}"
          for made in evidence["interruptions"]],
        *([] if kill else ["- The kill during a running workflow never happened."]),
        *[f"- Pull request {pull['url']}: {pull['state']}, {len(pull['commits'])} commits"
          for pull in evidence.get("pull_requests", [])],
        f"- Publication: {evidence.get('publication')}",
        f"- Automatic repair: {evidence.get('automatic_repair')}",
        f"- markupsafe: {evidence.get('markupsafe')}",
        f"- Total cost, microdollars: {(evidence.get('card') or {}).get('cost_micro')}",
        f"- Build: {(evidence.get('build') or {}).get('output_is_expected')}"]
    (directory / "evidence.md").write_text("\n".join(lines) + "\n")


def main():
    check(len(sys.argv) == 5, "usage: rehearse.py OWNER/REPO REQUEST_FILE EXPECTED_OUTPUT "
                              "EVIDENCE_DIR")
    repository, request, expected = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
    directory = Path(sys.argv[4]).resolve()
    directory.mkdir(parents=True, exist_ok=True)
    env = settings()
    token = env.get("KUMONREN_TOKEN", "")
    secrets = [value for name, value in env.items()
               if value and re.search("KEY|TOKEN|SECRET|PASSWORD", name)
               and not name.endswith("TOKENS")]
    evidence = {"started": now(), "repository": repository, "result": "failed",
                "interventions": 0, "interruptions": [], "temporary_errors": []}
    try:
        check(token, ".env has no KUMONREN_TOKEN")
        check(env.get("REHEARSAL_REPOSITORY") == repository,
              "REHEARSAL_REPOSITORY of .env is another repository")
        check(env.get("KUMONREN_AUTONOMY") == "full", "KUMONREN_AUTONOMY is not full")
        text, wanted = request.read_text(), expected.read_bytes()
        check(not pulls(repository), "the repository had a pull request before")
        connect_forge()
        reviewer = publish_reviewer(token)
        task, workflows = create_card(token, repository, text, reviewer,
                                      env.get("KUMONREN_MODEL"))
        try:
            watch(token, repository, task, evidence)
        finally:
            if card := evidence.get("card"):
                evidence["reviews"] = reviews(token, task, card)
            log = compose("logs", "--no-log-prefix", "forge-proxy")
            (directory / "proxy.log").write_text(scrubbed(log, secrets))
            evidence["publication"] = publications(log)
        final = judge(repository, workflows, evidence)
        build(repository, final, wanted, evidence)
        evidence["result"] = "passed"
    except (Exception, KeyboardInterrupt) as error:
        evidence["result"] = f"failed: {type(error).__name__}: {error}"
    finally:
        # What is at GitHub is worth keeping when the card failed too.
        if "pull_requests" not in evidence:
            try:
                evidence["pull_requests_ever_opened"] = len(pulls(repository))
                evidence["workflow_runs"] = workflow_runs(repository)
            except (Failed, OSError, ValueError, subprocess.TimeoutExpired) as error:
                evidence["temporary_errors"].append({"at": now(), "error": str(error)[:200]})
        evidence["ended"] = now()
        write(directory, evidence, secrets)
    if evidence["result"] != "passed":
        sys.exit(scrubbed(evidence["result"], secrets))
    print("dependency rehearsal: passed")


if __name__ == "__main__":
    main()
