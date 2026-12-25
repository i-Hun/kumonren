#!/usr/bin/env python3
"""An agent repairs a project that is behind an MCP server: it reads the files,
changes and tests them in its sandbox, and after one yes of the person it opens a
merge request, waits for its tests and writes under it (ADR-0070). Then it does the
same with full autonomy and asks nobody (ADR-0079). Everything of Kumonren is real.
deploy/compose/up.sh has to run first; sandbox-smoke.sh starts this after its own
checks."""

import json
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

import model
import server

HERE = Path(__file__).resolve().parent
DEPLOY = HERE.parents[2] / "deploy/compose"
RUN = str(int(time.time()))
QUESTION = f"repair the prices {RUN}"


def check(holds, message):
    if not holds:
        raise AssertionError(message)


def compose(*arguments, text=None, files=("compose.yaml", str(HERE / "compose.yaml"))):
    names = [part for file in files for part in ("--file", file)]
    done = subprocess.run(["docker", "compose", *names, *arguments], cwd=DEPLOY, input=text,
                          text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    check(done.returncode == 0, f"docker compose {arguments[0]}: {done.stderr[-2000:]}")
    return done.stdout


def operator(*arguments, text=None):
    return compose("exec", "-T", "hub", "/app/entrypoint.sh", "run", "server", *arguments,
                   text=text)


def wiremock(method, path, body=None):
    data = [] if body is None else ["--data-binary", "@-"]
    text = compose("exec", "-T", "provider", "curl", "-fsS", "-X", method,
                   "-H", "content-type: application/json", *data,
                   f"http://127.0.0.1:8080/__admin{path}",
                   text=None if body is None else json.dumps(body))
    return json.loads(text) if text.strip() else None


def calls():
    """The calls of tools that the server got, the oldest first."""
    bodies = [json.loads(entry["request"]["body"])
              for entry in reversed(wiremock("GET", "/requests")["requests"])
              if entry["request"]["url"] == "/mcp" and entry["request"]["body"]]
    return [(body["params"]["name"], body["params"]["arguments"])
            for body in bodies if body["method"] == "tools/call"]


class Session:
    def __init__(self, name):
        self.name = f"mcp-work-{name}-{RUN}"
        lines = (DEPLOY / ".env").read_text().splitlines()
        self.token = dict(line.split("=", 1) for line in lines if "=" in line)["KUMONREN_TOKEN"]
        self.url = f"http://127.0.0.1:4000/api/v1/sessions/{self.name}"

    def ask(self, method, path="", body=None):
        request = urllib.request.Request(
            self.url + path, method=method, data=body and json.dumps(body).encode(), headers={
                "authorization": f"Bearer {self.token}", "content-type": "application/json",
                "idempotency-key": self.name})
        with urllib.request.urlopen(request, timeout=20) as reply:
            return json.loads(reply.read())

    def turn(self, wanted, seconds=180):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            turn = self.ask("GET")["messages"][-1].get("turn") or {}
            if turn.get("state") == wanted:
                return turn
            check(turn.get("state") not in ("done", "failed", "waiting"), f"the turn is {turn}")
            time.sleep(1)
        raise AssertionError(f"the turn is not {wanted}: {turn}")


def connect():
    """Nobody writes down what the server can do."""
    loads = lambda: compose("logs", "--no-log-prefix", "mcp-gateway").count("loaded config from")
    before = loads()
    text = operator("read", "http://code:8080/mcp", "authorization", "/dev/stdin",
                    text=server.KEY)
    modes = {tool["name"]: tool["mode"] for tool in json.loads(text)["tools"]}
    check(modes == {"list_repository_tree": "allow", "get_repository_file": "allow",
                    "add_commit": "ask", "save_merge_request": "ask", "get_pipeline": "allow",
                    "create_note": "ask", "delete_branch": "ask_alone"}, f"modes: {modes}")
    operator("publish", "local", "company", "code", "/dev/stdin", text=text)
    operator("on", "local", "company", "code")
    operator("key", "local", "company", "code", "authorization", "/dev/stdin", text=server.KEY)
    # The hub that started a moment ago writes the configuration too.
    deadline = time.monotonic() + 60
    now, last = loads(), before
    while now == before or now != last or "code" not in operator("list"):
        check(time.monotonic() < deadline, "the gateway does not read of the server")
        time.sleep(3)
        now, last = loads(), now
    print("ok: a server was connected from what it says about itself")


def work():
    session = Session("asks")
    session.ask("POST", "/messages", {"text": QUESTION})
    turn = session.turn("waiting")
    made = [name for name, _ in calls()]
    check(sorted(made) == ["get_repository_file"] * 2 + ["list_repository_tree"],
          f"before a yes: {made}")
    print("ok: the agent read the project and tested its change without a question")
    card = turn["approval"]
    lines = card["arguments"].split("\n")
    check([line for line in lines if not line.startswith(" ") or line.startswith("   *")] == [
        "A plan of 4 calls, one after another. It ends when one of them fails.",
        "1. code/add_commit", "2. code/save_merge_request", "3. code/get_pipeline",
        '   * looks again each minute, for up to 5 minutes, while /status of the answer is "running"',
        '   * goes on only if /status of the answer is "success"', "   * needs no yes",
        "4. code/create_note",
        "   * IID is /iid of the answer to 2", "   * URL is /web_url of the answer to 2"],
          f"the card: {lines}")
    content = "\n".join(line.partition("| ")[2] for line in lines if "| " in line)
    check(content == server.FIXED, f"the person sees another content: {lines}")
    session.ask("POST", f"/turns/{turn['turn_id']}/approvals/{card['id']}",
                {"decision": "approve", "action_digest": card["action_digest"]})
    check("approval" not in session.turn("waiting"), "the person is asked twice")
    # A minute is too long for a check.
    compose("exec", "-T", "postgres", "psql", "--username=kumonren", "--dbname=kumonren",
            "--set=ON_ERROR_STOP=1", "--command", f"""
        update mcp_calls.step set look_at = now()
            where turn_id = '{turn['turn_id']}' and look_at is not null;
        update sessions.turn set waiting_until = now() where turn_id = '{turn['turn_id']}'""")
    turn = session.turn("done")
    check("The fix is in !7." in turn["answer"], f"the answer: {turn}")
    commit, request, first, tests, note = calls()[3:]
    check(commit[0] == "add_commit" and commit[1]["actions"] == [
        {"action": "update", "file_path": "price.py", "content": server.FIXED}], commit)
    check(request[0] == "save_merge_request" and request[1]["source_branch"] == "fix-total",
          request)
    check(first == tests and tests[0] == "get_pipeline", (first, tests))
    check(note == ("create_note", {"project_id": model.PROJECT, "merge_request_iid": 7,
                                   "body": "Ready: http://code/7"}), note)
    print("ok: one yes sent a commit, its merge request and, after its slow tests, a note there")


def work_alone():
    os.environ["KUMONREN_AUTONOMY"] = "full"
    compose("up", "--detach", "--no-deps", "--wait", "hub")
    before = len(calls())
    session = Session("alone")
    session.ask("POST", "/messages", {"text": QUESTION})
    turn = session.turn("done")
    check("The fix is in !7." in turn["answer"], f"the answer: {turn}")
    made = [name for name, _ in calls()[before:]]
    check(made[3:] == ["add_commit", "save_merge_request", "get_pipeline", "create_note"],
          f"without a question: {made}")
    print("ok: with full autonomy the same work asked nobody")


def main():
    services = ("hub", "engine", "provider")
    # A variable of the environment counts more than the .env of up.sh.
    os.environ["KUMONREN_AUTONOMY"] = "read"
    try:
        compose("up", "--detach", "--no-deps", "--force-recreate", "--wait", *services)
        wiremock("POST", "/mappings/import",
                 {"mappings": server.stubs() + model.script(QUESTION)})
        connect()
        work()
        work_alone()
        operator("off", "local", "company", "code")
    except BaseException:
        print(compose("logs", "--no-color", "--tail", "60", *services), file=sys.stderr)
        raise
    finally:
        del os.environ["KUMONREN_AUTONOMY"]
        compose("up", "--detach", "--no-deps", "--force-recreate", "--wait", *services,
                files=("compose.yaml",))
    print("work through an MCP server: ok")


if __name__ == "__main__":
    main()
