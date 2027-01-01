#!/usr/bin/env python3
"""Offline smoke for the shipped CLI. Build it with gleam export erlang-shipment."""

import argparse
import contextlib
import errno
import fcntl
import http.server
import json
import os
import pathlib
import pty
import select
import signal
import struct
import subprocess
import termios
import threading
import time
from typing import cast


ROOT = pathlib.Path(__file__).resolve().parents[3]
CLI = ROOT / "apps/cli/build/erlang-shipment/entrypoint.sh"
ENTER = b"\x1b[?1049h"
LEAVE = b"\x1b[?1049l"
PERSONAL = "/api/v1/sessions/personal"
TEAM = "/api/v1/teams/ops/sessions/work"
SCRATCH = "/api/v1/sessions/scratch"
BOARD = "/api/v1/board"
TEAM_BOARD = "/api/v1/teams/ops/board"
EVENTS = "/api/v1/turns/t1/events"
DECIDE = TEAM + "/turns/t1/approvals/a1"
DIGEST = "fixture-current-digest"
REPLY = "Streamed reply"
ATTACK = "\x1b[998m\u009b998m"
LAST_ARGUMENT = " end of the request"
PASTE_PREFIX = b"\x1b[20"
PASTE_END = b"\x1b[201~"
REJECTED = b"Input too long or contains controls. Not sent."
WAIT = 20


def message(text, sequence=1, turn=None):
    return dict(sequence=sequence, text=text, cancelled=False,
                correction_read=None, turn=turn)


class Hub(http.server.ThreadingHTTPServer):
    def __init__(self, mode):
        super().__init__(("127.0.0.1", 0), Handler)
        self.mode = mode
        self.seen = []
        self.phase = "history"
        self.approval = threading.Event()
        self.approved = threading.Event()
        self.board = []
        self.switch_requested = threading.Event()
        self.release_switch = threading.Event()
        self.waiting_reads = 0
        self.waiting_poll = threading.Event()
        self.card_requested = threading.Event()
        self.release_card = threading.Event()
        self.sent_text = "send report"

    def env(self):
        return dict(os.environ, TERM="xterm-256color", LANG="C.UTF-8",
                    KUMONREN_URL=f"http://127.0.0.1:{self.server_port}",
                    KUMONREN_TOKEN="tui-fixture")


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def reply(self, status, data):
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps(data).encode())

    def observed(self, body=None):
        self.server.seen.append((self.command, self.path,
                                 self.headers.get("Authorization"), body))
        return self.headers.get("Authorization") == "Bearer tui-fixture"

    def do_GET(self):
        hub = self.server
        if not self.observed():
            return self.reply(401, {"error": "missing_fixture_auth"})
        if self.path == "/api/v1/sessions":
            return self.reply(200, {"next_cursor": None, "sessions": [
                dict(name="personal", team=None, title="Personal notes",
                     last_message_at="2026-01-01T00:00:00Z"),
                dict(name="work", team="ops", title="Work notes" + ATTACK,
                     last_message_at="2026-01-01T00:00:00Z"),
            ]})
        if self.path == BOARD:
            if hub.board is None:
                return self.reply(503, {"error": "board_offline" + ATTACK})
            return self.reply(200, dict(tasks=hub.board, plans=[], ask_before_plan=False))
        if self.path == TEAM_BOARD:
            return self.reply(200, {"tasks": [dict(title="Review budget" + ATTACK,
                                                    status="ready")]})
        if self.path == TEAM and hub.mode.startswith("switch-") and not hub.switch_requested.is_set():
            hub.switch_requested.set()
            if not hub.release_switch.wait(WAIT) or hub.mode == "switch-failure":
                return self.reply(503, {"error": "switch_unavailable"})
        if self.path == EVENTS:
            return self.stream()
        if self.path == PERSONAL and hub.mode == "error":
            return self.reply(503, {"error": "fixture_unavailable"})
        if self.path == SCRATCH:
            return self.reply(200, {"messages": []})
        if self.path not in (PERSONAL, TEAM):
            return self.reply(404, {"error": "unknown_session"})
        messages = [message("Team history" + ATTACK if self.path == TEAM else "Personal history")]
        target = PERSONAL if hub.mode in ("line", "switch-failure") else TEAM
        if hub.phase != "history" and self.path == target:
            turn = dict(turn_id="t1", state=hub.phase)
            if hub.phase == "waiting":
                turn["approval"] = dict(id="a1", tool="publish_report",
                                        arguments="x" * 6000 + ATTACK + LAST_ARGUMENT,
                                        action_digest=DIGEST, expires_at="later",
                                        earlier_outcome_unknown=False)
            if hub.phase == "done":
                turn["answer"] = REPLY + " — complete"
            messages.append(message(hub.sent_text, 2, turn))
            if hub.phase == "waiting":
                hub.waiting_reads += 1
                # Open, settle, and follow read the card before the prompt.
                # A later read is the waiter's liveness poll.
                if hub.waiting_reads >= 4:
                    hub.waiting_poll.set()
                # The follow read is the last one before the prompt.
                if hub.mode == "long-refused" and hub.waiting_reads == 3:
                    hub.card_requested.set()
                    if not hub.release_card.wait(WAIT):
                        return self.reply(503, {"error": "card_not_released"})
        return self.reply(200, {"messages": messages})

    def do_POST(self):
        hub = self.server
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if not self.observed(body):
            return self.reply(401, {"error": "missing_fixture_auth"})
        if self.path in (PERSONAL + "/messages", TEAM + "/messages"):
            if not self.headers.get("Idempotency-Key"):
                return self.reply(400, {"error": "missing_request_key"})
            hub.sent_text = body["text"]
            hub.phase = "done" if hub.mode == "line" or hub.mode.startswith("switch-") else "running"
            return self.reply(202, {"sequence": 2})
        if self.path == DECIDE and hub.phase == "waiting" and body == {
                "decision": "approve", "action_digest": DIGEST}:
            hub.phase = "done"
            hub.approved.set()
            return self.reply(200, {})
        return self.reply(400, {"error": "unexpected_post"})

    def stream(self):
        hub = cast(Hub, self.server)
        self.protocol_version = "HTTP/1.1"
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Transfer-Encoding", "chunked")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True

        def chunk(data):
            self.wfile.write(f"{len(data):x}\r\n".encode() + data + b"\r\n")
            self.wfile.flush()

        def event(sequence, kind, **fields):
            data = json.dumps(dict(sequence=sequence, kind=kind, turn_id="t1",
                                   facts={"request_id": "r1"}, **fields))
            payload = f"id: {sequence}\nretry: 2000\ndata: {data}\n\n".encode()
            # Let the client deliver the first body while the server is still waiting.
            if sequence == 1:
                payload += b": " + b" " * 4096 + b"\n\n"
            chunk(payload)

        event(1, "answer.delta", text=REPLY + ATTACK)
        deadline = time.monotonic() + WAIT
        # httpc can keep a chunk received with the headers until more bytes arrive.
        while not hub.approval.wait(0.05) and time.monotonic() < deadline:
            chunk(b": keep-alive\n\n")
        if hub.approval.is_set():
            hub.phase = "waiting"
            event(2, "approval.requested")
            if hub.approved.wait(WAIT):
                event(3, "turn.done")
        chunk(b"")


@contextlib.contextmanager
def fixture(mode):
    with Hub(mode) as hub:
        thread = threading.Thread(target=hub.serve_forever, daemon=True)
        thread.start()
        try:
            yield hub
        finally:
            hub.release_switch.set()
            hub.release_card.set()
            hub.shutdown()
            thread.join()


class Terminal:
    def __init__(self, hub, *options, size=(26, 100)):
        pid, fd = pty.fork()
        if not pid:
            self.resize_fd(*size, 0)
            os.execve(CLI, [str(CLI), "run", "chat", *options], hub.env())
        self.pid, self.fd = pid, fd
        self.initial = termios.tcgetattr(fd)
        os.set_blocking(fd, False)
        self.data = b""
        self.at = 0

    @staticmethod
    def resize_fd(rows, cols, fd):
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))

    def resize(self, rows, cols):
        self.resize_fd(rows, cols, self.fd)

    def __enter__(self):
        return self

    def __exit__(self, *_exc):
        if self.pid is not None:
            os.kill(self.pid, signal.SIGKILL)
            os.waitpid(self.pid, 0)
        os.close(self.fd)

    def send(self, data):
        deadline = time.monotonic() + WAIT
        while data:
            left = deadline - time.monotonic()
            assert left > 0, "PTY did not accept input"
            readable, writable, _ = select.select([self.fd], [self.fd], [], left)
            if readable:
                self.read(deadline)
            if writable:
                data = data[os.write(self.fd, data):]

    def read(self, deadline):
        if not select.select([self.fd], [], [], max(0, deadline - time.monotonic()))[0]:
            return False
        try:
            received = os.read(self.fd, 65536)
        except OSError as err:
            if err.errno != errno.EIO:
                raise
            return False
        self.data += received
        return bool(received)

    def expect(self, *needles):
        deadline = time.monotonic() + WAIT
        while True:
            found = [(at, needle) for needle in needles if (at := self.data.find(needle, self.at)) != -1]
            if found:
                at, needle = min(found)
                self.at = at + len(needle)
                return needle
            if time.monotonic() >= deadline or not self.read(deadline):
                raise AssertionError(
                    f"PTY did not emit {needles!r}; "
                    f"first output={self.data[:200]!r}; last output={self.data[-600:]!r}"
                )

    def finish(self, code=0):
        deadline = time.monotonic() + WAIT
        while self.read(deadline):
            assert time.monotonic() < deadline, "PTY did not close"
        while True:
            pid, status = os.waitpid(self.pid, os.WNOHANG)
            if pid:
                break
            assert time.monotonic() < deadline, "CLI did not exit"
            time.sleep(0.01)
        self.pid = None
        assert os.waitstatus_to_exitcode(status) == code, self.data[-1200:]
        assert termios.tcgetattr(self.fd) == self.initial, "terminal modes not restored"


def enter():
    with fixture("enter") as hub, Terminal(hub, "--tui", "personal") as tty:
        tty.expect(ENTER)
        tty.expect(b"Personal history")
        tty.send(b"/quit\r")
        tty.expect(LEAVE)
        tty.finish()
        assert hub.seen == [("GET", PERSONAL, "Bearer tui-fixture", None)]


def tui():
    with fixture("tui") as hub, Terminal(hub, "--tui", "personal") as tty:
        tty.expect(ENTER)
        tty.expect(b"Personal history")
        tty.send(b"/list\r")
        tty.expect(b"Work notes")
        tty.send(b"/cards\r")
        tty.expect(b"No cards")
        hub.board = None
        tty.send(b"/cards\r")
        tty.expect(b"board_offline")
        tty.send(b"/open work --team ops\r")
        tty.expect(b"Team history")
        tty.send(b"send reporx\x7ft\r")
        tty.expect(REPLY.encode())
        tty.send(b"y")  # An unfinished pre-approval line cannot count as yes.
        tty.expect(b"> y")
        hub.approval.set()
        tty.expect(b"publish_report")
        tty.expect(b"Allow this once? [y/n]")
        tty.send(b"\r")
        tty.expect(b"Not sent.")
        assert not any(method == "POST" and path == DECIDE for method, path, *_ in hub.seen)
        tty.expect(b"Allow this once? [y/n]")  # The rejected answer closed its prompt.
        tty.send(b"y" + b"x" * 5000 + b"\r")  # No truncated input may approve.
        tty.expect(b"Input too long")
        assert not any(method == "POST" and path == DECIDE for method, path, *_ in hub.seen)
        tty.send(b"y")
        tty.expect(b"> y")
        tty.send(b"\r")
        tty.expect(b"complete")
        tty.send(b"/cards\r")  # Do not wait for the chat driver to finish draining.
        tty.expect(b"Cards: ops")
        tty.expect(b"ready")
        tty.expect(b"Review budget")
        tty.resize(12, 40)
        tty.expect(b"\x1b[12;1H> ")
        tty.send(b"/chat\r")
        tty.expect(b"Conversation: work")
        tty.expect(b"complete")
        tty.expect(b"\x1b[12;1H> ")
        tty.send(b"/new scratch\r")
        tty.expect(b"Conversation: scratch")
        tty.send(b"/quit\r")
        tty.expect(LEAVE)
        tty.finish()
        assert b"\x1b[998m" not in tty.data and b"\xc2\x9b" not in tty.data
        assert [item for item in hub.seen if item[0] == "POST"] == [
            ("POST", TEAM + "/messages", "Bearer tui-fixture", {"text": "send report"}),
            ("POST", DECIDE, "Bearer tui-fixture", {"decision": "approve", "action_digest": DIGEST}),
        ]
        assert all(auth == "Bearer tui-fixture" for _, _, auth, _ in hub.seen)
        paths = [path for method, path, *_ in hub.seen if method == "GET"]
        for required in (PERSONAL, "/api/v1/sessions", TEAM, BOARD, EVENTS, TEAM_BOARD, SCRATCH):
            assert required in paths, paths
        assert paths.count(BOARD) == 2


def begin_split_paste(tty, blocked_frame):
    # Wait for each byte to be processed: several keys can share one paint.
    for byte in PASTE_PREFIX:
        tty.send(bytes([byte]))
        tty.expect(blocked_frame)


def scope_switch(mode, command, visible, expected, *, split_paste=False):
    with fixture(mode) as hub, Terminal(hub, "--tui", "personal") as tty:
        tty.expect(b"Personal history")
        tty.send(command + b"\r")
        assert hub.switch_requested.wait(WAIT), "scope GET did not start"
        if split_paste:
            begin_split_paste(tty, b"Opening conversation; input ignored.\x1b[K")
        else:
            # If the old editor accepts the draft, wait for its Enter to clear it
            # before releasing the GET. The fixed editor rejects the entire draft.
            tty.send(b"before completion")
            if tty.expect(b"> before completion", b"Opening conversation; input ignored.") == b"> before completion":
                tty.send(b"\r")
                tty.expect(b"\x1b[26;1H> \x1b[K")
            else:
                tty.send(b"\r")
        assert not any(method == "POST" for method, *_ in hub.seen)
        hub.release_switch.set()
        tty.expect(visible)
        if split_paste:
            tty.send(b"0~before completion" + PASTE_END + b"\r")
            assert tty.expect(REJECTED, b"complete") == REJECTED, hub.seen
            assert not any(method == "POST" for method, *_ in hub.seen), hub.seen
            tty.send(PASTE_PREFIX + b"0~after completion" + PASTE_END + b"\r")
        else:
            tty.send(b"after completion\r")
        tty.expect(b"complete")
        tty.send(b"/quit\r")
        tty.expect(LEAVE)
        tty.finish()
        posts = [(path, body) for method, path, _, body in hub.seen if method == "POST"]
        assert posts == [(expected + "/messages", {"text": "after completion"})], posts


def switch_success():
    scope_switch("switch-success", b"/open work --team ops", b"Team history", TEAM)


def switch_split_paste():
    scope_switch("switch-success", b"/open work --team ops", b"Team history", TEAM,
                 split_paste=True)


def switch_failure():
    scope_switch("switch-failure", b"/new work --team ops", b"switch_unavailable", PERSONAL)


def hidden_approval(initially_hidden, *, split_paste=False):
    size = (5, 22) if initially_hidden else (26, 100)
    question = b"Allow this once? [y/n]"
    with fixture("resize-approval") as hub:
        hub.phase = "waiting"
        with Terminal(hub, "--tui", "work", "--team", "ops", size=size) as tty:
            tty.expect(ENTER)
            if initially_hidden:
                assert hub.waiting_poll.wait(WAIT), "hidden question was not polled"
            else:
                tty.expect(question)
                tty.send(b"y")
                tty.expect(b"> y")
                tty.resize(5, 22)
            resize_frame = b"Resize terminal\x1b[K"
            tty.expect(resize_frame)
            if split_paste:
                begin_split_paste(tty, resize_frame)
            else:
                # Replace rather than append to the visible draft in the old editor.
                tty.send(b"\x15y")
                tty.expect(resize_frame)
            tty.resize(26, 100)
            tty.expect(question)
            if split_paste:
                tty.send(b"0~y" + PASTE_END + b"\r")
                assert tty.expect(REJECTED, b"complete") == REJECTED, hub.seen
            else:
                tty.send(b"\r")
                tty.expect(b"Not sent.", b"complete")
            assert not any(method == "POST" for method, *_ in hub.seen), hub.seen
            if not split_paste:
                tty.expect(question)
            tty.send(b"y\r")
            tty.expect(b"complete")
            tty.send(b"/quit\r")
            tty.expect(LEAVE)
            tty.finish()
            assert [item for item in hub.seen if item[0] == "POST"] == [
                ("POST", DECIDE, "Bearer tui-fixture", {"decision": "approve", "action_digest": DIGEST}),
            ]


def approval_opens_hidden():
    hidden_approval(initially_hidden=True)


def approval_becomes_hidden():
    hidden_approval(initially_hidden=False)


def approval_split_paste():
    hidden_approval(initially_hidden=False, split_paste=True)


def long_approval():
    question = b"Allow this once? [y/n]"
    end = LAST_ARGUMENT.strip().encode()
    with fixture("long-approval") as hub:
        hub.phase = "waiting"
        with Terminal(hub, "--tui", "work", "--team", "ops", size=(24, 80)) as tty:
            tty.expect(b"Tool: publish_report")  # The request opens at its start.
            tty.expect(question)
            assert end not in tty.data
            tty.send(b"/down\r" * 4)
            tty.expect(end)
            tty.resize(12, 50)
            tty.expect(b"Tool: publish_report")
            tty.expect(question)
            tty.send(b"/down\r" * 20)
            tty.expect(end)
            tty.send(b"/up\r" * 20)
            tty.expect(b"Team history")
            assert not any(method == "POST" for method, *_ in hub.seen), hub.seen
            tty.send(b"n\x7fy\r")
            tty.expect(b"complete")
            tty.send(b"/quit\r")
            tty.expect(LEAVE)
            tty.finish()


def long_refused():
    refused = b"Wait for the current turn to end."
    with fixture("long-refused") as hub:
        hub.phase = "waiting"
        with Terminal(hub, "--tui", "work", "--team", "ops", size=(24, 80)) as tty:
            tty.expect(b"Team history")
            assert hub.card_requested.wait(WAIT), "card GET did not start"
            tty.send(b"/new scratch\r")
            tty.expect("Opening conversation…".encode())
            hub.release_card.set()
            tty.expect(refused)
            start = tty.data.rfind(b"\x1b[1;1H", 0, tty.at)
            frame = tty.data[start:tty.at]
            assert b"Tool: publish_report" in frame, frame
            tty.send(b"/quit\r")
            tty.expect(LEAVE)
            tty.finish()
            assert not any(method == "POST" for method, *_ in hub.seen), hub.seen


def restoration():
    with fixture("error") as hub, Terminal(hub, "--tui", "personal") as tty:
        tty.expect(ENTER)
        tty.expect(LEAVE)
        tty.expect(b"fixture_unavailable")
        tty.finish(1)
    with fixture("interrupt") as hub, Terminal(hub, "--tui", "personal") as tty:
        tty.expect(ENTER)
        tty.expect(b"Personal history")
        tty.send(b"\x03")
        tty.expect(LEAVE)
        tty.finish()
    with fixture("interrupt") as hub, Terminal(hub, "--tui", "personal") as tty:
        tty.expect(ENTER)
        tty.expect(b"Personal history")
        os.kill(tty.pid, signal.SIGTERM)
        tty.expect(LEAVE)
        tty.finish()


def line():
    with fixture("line") as hub:
        result = subprocess.run([CLI, "run", "chat", "personal"], env=hub.env(),
                                input=b"send report\n/quit\n", capture_output=True, timeout=WAIT)
        assert result.returncode == 0, result.stderr
        assert b"Personal history" in result.stdout and b"Streamed reply" in result.stdout
        assert ENTER not in result.stdout and LEAVE not in result.stdout
        assert [item for item in hub.seen if item[0] == "POST"] == [
            ("POST", PERSONAL + "/messages", "Bearer tui-fixture", {"text": "send report"}),
        ]


def non_tty():
    with fixture("non-tty") as hub:
        result = subprocess.run([CLI, "run", "chat", "--tui"], env=hub.env(),
                                input=b"", capture_output=True, timeout=WAIT)
        assert result.returncode == 2, result.stderr
        assert b"requires a terminal" in result.stderr, result.stderr
        assert not result.stdout and not hub.seen


if __name__ == "__main__":
    cases = {fn.__name__: fn for fn in (
        enter, tui, switch_success, switch_split_paste, switch_failure,
        approval_opens_hidden, approval_becomes_hidden, approval_split_paste,
        long_approval, long_refused, restoration, line, non_tty,
    )}
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("case", nargs="?", choices=cases)
    chosen = parser.parse_args().case
    for name, exercise in cases.items():
        if chosen is None or chosen == name:
            exercise()
            print(f"{name}: passed")
