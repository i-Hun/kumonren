#!/usr/bin/env python3
"""Offline contract test: the shell probe talks to a stateful curl stand-in."""

from copy import deepcopy
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile
import unittest
from urllib.parse import parse_qs, urlsplit


PROBE = Path(__file__).with_name("upgrade-probe.sh").resolve()
PRIOR = {"version": 7, "text": "Original instructions\n\n"}
MARKER = "UPGRADE CHECK FAILED: "


def curl(args):
    """Serve the public API and the provider mapping operations without sockets."""
    store = Path(os.environ["PROBE_FIXTURE"])
    state = json.loads(store.read_text())
    url = urlsplit(next(arg for arg in args if arg.startswith("http://")))
    path = url.path
    method = args[args.index("-X") + 1] if "-X" in args else "GET"
    body = None
    for option in ("-d", "--data-binary"):
        if option in args:
            method = "POST" if method == "GET" else method
            data = args[args.index(option) + 1]
            body = Path(data[1:]).read_bytes() if data.startswith("@") else data.encode()
    reply = None
    if url.netloc == "provider.fixture":
        mappings = state["mappings"]
        assert not any("authorization:" in arg.lower() for arg in args)
        if method == "POST" and path == "/__admin/mappings":
            assert not state.get("upgraded"), "provider mapping re-created after upgrade"
            reply = json.loads(body)
            key = f"00000000-0000-0000-0000-{len(mappings) + 1:012}"
            reply["id"] = key
            mappings[key] = reply
        elif method == "DELETE" and path.startswith("/__admin/mappings/"):
            del mappings[path.rsplit("/", 1)[-1]]
        else:
            raise AssertionError((method, path))
    else:
        assert url.netloc == "hub.fixture" and "authorization: Bearer fixture" in args
        assert path.startswith("/api/v1/")
        if method == "GET" and state.get("failed_read", {}).get("path") == path:
            failure = state["failed_read"]
            if "-w" in args:
                print(failure["status"], end="")
            print("curl: intercepted failed request", file=sys.stderr)
            sys.exit(failure["exit"])
        if path == "/api/v1/instructions":
            if method == "PUT":
                change = json.loads(body)
                assert change["seen"] == state["setting"]["version"]
                state["setting"] = {"version": change["seen"] + 1, "text": change["text"]}
                state["writes"].append("instructions")
            else:
                reply = state["raw_instructions"].encode() if "raw_instructions" in state else state["setting"]
        else:
            _, _, _, resource, name, *suffix = path.split("/")
            assert resource == "sessions"
            if suffix == ["files"] and method == "POST":
                file = {"id": "attachment-id", "name": parse_qs(url.query)["name"][0],
                        "bytes": len(body), "turn_id": None}
                session = state["sessions"].setdefault(name, {
                    "session_id": "session-id", "messages": [], "files": [],
                })
                session["files"].append(file)
                state["bytes"] = body.hex()
                reply = file
            else:
                session = state["sessions"][name]
                if not suffix:
                    reply = {k: v for k, v in session.items() if k != "files"}
                elif suffix == ["files"]:
                    reply = {"files": session["files"]}
                elif suffix == ["files", "attachment-id"]:
                    if "bytes" not in state:
                        if "-w" in args:
                            print("404", end="")
                        print("curl: (22) The requested URL returned error: 404", file=sys.stderr)
                        sys.exit(22)
                    reply = bytes.fromhex(state["bytes"])
                elif suffix == ["messages"] and method == "POST":
                    ask = json.loads(body)
                    messages = session["messages"]
                    text = ask["text"]
                    if not messages:
                        file, = session["files"]
                        assert ask["files"] == [file["id"]]
                        text += f"\n\n[attached file {file['id']}: {file['name']}, {file['bytes']} bytes]"
                    state["writes"].append("message")
                    context = []
                    if messages:
                        context = [{"role": "user", "content": messages[0]["text"]},
                                   {"role": "assistant", "content": json.loads(messages[0]["turn"]["answer"])["text"]}]
                        context = [message for message in context if message["role"] != state.get("omit_model_role")]
                    context.append({"role": "user", "content": text})
                    request = json.dumps({"messages": context})
                    candidates = []
                    for mapping in state["mappings"].values():
                        match = mapping.get("request", {})
                        if match.get("urlPath") != "/v1/chat/completions" or match.get("method") != "POST":
                            continue
                        patterns = match["bodyPatterns"]
                        if all(value in request if kind == "contains" else
                               re.fullmatch(value, request) is None
                               for pattern in patterns for kind, value in pattern.items()):
                            candidates.append(mapping)
                    sequence = len(messages) + 1
                    turn = {"turn_id": f"turn-{sequence}", "state": "failed"}
                    if candidates:
                        first = min(candidates, key=lambda mapping: mapping["priority"])
                        answer = first["response"]["jsonBody"]["choices"][0]["message"]["content"]
                        turn.update(state="done", answer=json.dumps({"text": answer}))
                    messages.append({"sequence": sequence, "text": text, "turn": turn})
                    reply = {"replayed": False, "sequence": sequence}
                else:
                    raise AssertionError((method, path))
    store.write_text(json.dumps(state))
    if reply is not None:
        if not isinstance(reply, bytes):
            reply = json.dumps(reply).encode()
        if "-o" in args:
            Path(args[args.index("-o") + 1]).write_bytes(reply)
        else:
            sys.stdout.buffer.write(reply)
    if "-w" in args:
        print("200", end="")


class UpgradeProbe(unittest.TestCase):
    def run_probe(self, phase):
        return subprocess.run(["bash", str(PROBE), phase, str(self.state_dir)], env=self.env,
                              capture_output=True, text=True, timeout=10, check=False)

    def setUp(self):
        work = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.state_dir = work / "probe"
        self.state_dir.mkdir()
        fake = work / "curl"
        fake.write_text(f"#!/bin/sh\nexec {shlex.quote(sys.executable)} {shlex.quote(__file__)} curl \"$@\"\n")
        fake.chmod(0o700)
        self.store = work / "fixture.json"
        self.env = dict(os.environ, PATH=f"{work}:{os.environ['PATH']}",
                        PROBE_FIXTURE=str(self.store), KUMONREN_URL="http://hub.fixture",
                        KUMONREN_TOKEN="fixture", PROVIDER_URL="http://provider.fixture")
        self.initial = {"sessions": {}, "setting": PRIOR, "writes": [],
                        "mappings": {"unrelated": {"request": {"urlPath": "/unrelated"}}}}
        self.store.write_text(json.dumps(self.initial))
        result = self.run_probe("seed")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.seeded = json.loads(self.store.read_text())
        self.seeded["upgraded"] = True
        self.seed_log = result.stdout

    def verify(self, state):
        self.store.write_text(json.dumps(state))
        result = self.run_probe("verify")
        return result, json.loads(self.store.read_text())

    def test_same_thread_is_continued_and_prior_instructions_restored(self):
        result, state = self.verify(self.seeded)
        self.assertEqual(result.returncode, 0, result.stderr)
        name, = self.seeded["sessions"]
        self.assertRegex(name, r"^upgrade-[0-9a-f]{16}$")
        self.assertIn(f"UPGRADE SEED VERIFIED: {name}", self.seed_log.splitlines())
        self.assertEqual(list(state["sessions"]), [name])
        before, after = self.seeded["sessions"][name], state["sessions"][name]
        self.assertEqual(after["session_id"], before["session_id"])
        self.assertEqual(len(after["messages"]), 2)
        self.assertEqual(after["messages"][0], before["messages"][0])
        self.assertEqual(after["messages"][1]["turn"]["state"], "done")
        self.assertEqual(state["setting"], {"version": 9, "text": PRIOR["text"]})
        self.assertEqual(state["writes"], ["instructions", "message", "message", "instructions"])
        self.assertEqual(state["mappings"], self.initial["mappings"])

    def test_provider_requires_both_prior_question_and_reply(self):
        for omitted in ("user", "assistant"):
            with self.subTest(role=omitted):
                state = deepcopy(self.seeded)
                state["omit_model_role"] = omitted
                result, actual = self.verify(state)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("did not finish", result.stderr)
                self.assertNotIn(MARKER, result.stderr)
                self.assertEqual(actual["setting"], state["setting"])

    def test_changed_or_missing_old_state_stops_before_any_write(self):
        mutations = {
            "attachment bytes changed": lambda state, _: state.update(bytes="00" + state["bytes"][2:]),
            "attachment bytes are missing": lambda state, _: state.pop("bytes"),
            "attachment metadata changed or is missing": (
                lambda _, session: session["files"][0].update(bytes=0),
                lambda _, session: session["files"].clear(),
            ),
            "instructions text changed or is missing": lambda state, _: state["setting"].update(text="different"),
            "instructions version changed or is missing": lambda state, _: state["setting"].update(version=0),
            "session id changed or is missing": lambda _, session: session.update(session_id="replacement"),
            "first message or its finished reply changed or is missing": (
                lambda _, session: session["messages"][0].update(text="different"),
                lambda _, session: session["messages"].clear(),
                lambda _, session: session["messages"][0]["turn"].update(answer='{"text":"different"}'),
            ),
        }
        for diagnostic, changes in mutations.items():
            for change in changes if isinstance(changes, tuple) else (changes,):
                with self.subTest(diagnostic=diagnostic):
                    state = deepcopy(self.seeded)
                    change(state, next(iter(state["sessions"].values())))
                    result, actual = self.verify(state)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual([line for line in result.stderr.splitlines() if line.startswith(MARKER)],
                                     [MARKER + diagnostic])
                    self.assertEqual(actual, state)

    def test_confirmed_original_session_404_is_marked(self):
        state = deepcopy(self.seeded)
        session, = state["sessions"]
        state["failed_read"] = {"path": f"/api/v1/sessions/{session}", "exit": 22, "status": "404"}
        result, actual = self.verify(state)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(MARKER + "original session is missing", result.stderr.splitlines())
        self.assertEqual(actual, state)

    def test_failed_reads_are_not_evidence_of_data_loss(self):
        session, = self.seeded["sessions"]
        for path, exit_code, status in (
            ("/api/v1/instructions", 22, "401"),
            ("/api/v1/instructions", 22, "404"),
            ("/api/v1/instructions", 22, "503"),
            (f"/api/v1/sessions/{session}/files/attachment-id", 28, "404"),
            (f"/api/v1/sessions/{session}", 7, "000"),
        ):
            with self.subTest(path=path, exit_code=exit_code, status=status):
                state = deepcopy(self.seeded)
                state["failed_read"] = {"path": path, "exit": exit_code, "status": status}
                result, actual = self.verify(state)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("kind upgrade probe:", result.stderr)
                self.assertNotIn(MARKER, result.stderr)
                self.assertEqual(actual, state)

    def test_invalid_responses_are_not_evidence_of_data_loss(self):
        for replacement in ('{', '{}', '{"text":"other","version":"bad"}'):
            with self.subTest(replacement=replacement):
                state = deepcopy(self.seeded)
                state["raw_instructions"] = replacement
                result, actual = self.verify(state)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("kind upgrade probe:", result.stderr)
                self.assertNotIn(MARKER, result.stderr)
                self.assertEqual(actual, state)
        state = deepcopy(self.seeded)
        next(iter(state["sessions"].values()))["messages"][0]["turn"]["answer"] = "{"
        result, actual = self.verify(state)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("kind upgrade probe:", result.stderr)
        self.assertNotIn(MARKER, result.stderr)
        self.assertEqual(actual, state)


if __name__ == "__main__":
    if sys.argv[1:2] == ["curl"]:
        curl(sys.argv[2:])
    else:
        unittest.main()
