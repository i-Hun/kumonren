"""The shipped engine and two scripted HTTP peers on Linux loopback."""

import json
import os
import signal
import subprocess
import threading
import time
import uuid
from contextlib import contextmanager
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

SHIPMENT = Path(__file__).resolve().parents[3] / "apps/engine/build/erlang-shipment"
IMAGE = "kumonren-gleam-tc:1.19.2"


def check(holds, message):
    if not holds:
        raise AssertionError(message)


@dataclass
class Refused:
    status: int
    code: str


class Request(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        hub = self.server
        try:
            body = json.loads(self.rfile.read(int(self.headers["content-length"])))
            with hub.lock:
                reply, gate = hub.script(self.path, self.headers, body)
            status = 204 if reply is None else 200
            if isinstance(reply, Refused):
                status, reply = reply.status, {"error": reply.code}
            # A blocked model or command must not block another worker or renewal.
            if gate is not None:
                check(gate.wait(60), f"unanswered {self.path}")
            if self.path.endswith("/commands"):
                with hub.lock:
                    hub.running.remove(self.headers["X-Kumonren-Turn-Id"])
            data = json.dumps(reply).encode() if reply is not None else b""
        except Exception as error:
            hub.error = error
            self.send_error(500)
            return
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            # A command can outlive the engine that sent it.
            return


class Hub(ThreadingHTTPServer):
    # All workers connect in the same moment when the engine starts.
    request_queue_size = 64

    def __init__(self, turns, *, output=None, lease=30, rounds=1, shared=False):
        super().__init__(("127.0.0.1", 0), Request)
        self.url = f"http://127.0.0.1:{self.server_port}"
        self.lock = threading.Lock()
        self.error = None
        self.output = output
        self.rounds = rounds
        self.lease = lease
        self.queue = list(turns)
        self.history = {turn: [] for turn in turns}
        self.holds = {}
        self.claims = []
        self.owners = {}
        self.expiry = {}
        self.models = []
        self.commands = []
        self.shared = shared
        self.running = set()
        self.waiting = threading.Event()
        self.releases = []
        self.finished = []

    def hold(self, action, turn):
        gate = threading.Event()
        self.holds[action, turn] = gate
        return gate

    def __enter__(self):
        threading.Thread(target=self.serve_forever, args=(0.05,), daemon=True).start()
        return self

    def __exit__(self, *args):
        for gate in self.holds.values():
            gate.set()
        self.shutdown()
        self.server_close()
        self.raise_errors()

    def raise_errors(self):
        if self.error is not None:
            raise self.error

    def script(self, path, headers, body):
        # The existing scenarios run against a hub from before long polling.
        if path == "/internal/v1/turns/signals":
            return Refused(404, "not_found"), None
        auth = headers["Authorization"]
        key = headers["Idempotency-Key"]
        if path == "/internal/v1/turns/claim":
            check(key and key not in self.claims, f"reused claim key {key}")
            self.claims.append(key)
            for turn in list(self.owners):
                if time.monotonic() >= self.expiry[turn]:
                    del self.owners[turn]
                    self.queue.append(turn)
            if not self.queue:
                return None, None
            if self.shared:
                # A new engine may recover the old journal, not start another
                # session on the same sandbox before the driver returns.
                if self.owners:
                    return None, None
                if self.running:
                    previous, = self.running
                    if previous not in self.queue:
                        self.waiting.set()
                        return None, None
                    self.queue.remove(previous)
                    self.queue.insert(0, previous)
            turn = self.queue.pop(0)
            token = f"{turn}-{key}"
            self.owners[turn] = token
            self.expiry[turn] = time.monotonic() + self.lease
            return {
                "turn_id": turn, "token": token, "claim_seconds": self.lease,
                "model": "synthetic", "model_profile": "guided", "reports": [], "tools": [],
                "question": turn,
                "sandbox": {"url": self.url, "name": "local" if self.shared else turn,
                            "key": "sandbox-key", "home": "kept"},
            }, None

        _, turn, action = path.rsplit("/", 2)
        if path == f"/v1/sandboxes/{turn}/commands":
            check(auth == "Bearer sandbox-key", "wrong sandbox key")
            sandbox, turn = turn, headers["X-Kumonren-Turn-Id"]
            check(turn in self.owners and headers["X-Kumonren-Turn-Token"] == self.owners[turn],
                  "missing or stale claim proof at launcher")
            check(sandbox == ("local" if self.shared else turn), "wrong sandbox")
            check(not self.shared or not self.running, "overlapping sessions")
            self.running.add(turn)
            events = self.history[turn]
            gate = self.holds.get((action, turn))
            asked = events[-2]["tool_calls"][0]["id"]
            check(events[-1] == {"kind": "started", "call_id": asked}, "unrecorded dispatch")
            self.commands.append(turn)
            return {"exit_code": 0, "timed_out": False, "cut": False, "output": self.output}, gate

        gate = self.holds.get((action, turn))
        events = self.history[turn]
        check(path == f"/internal/v1/turns/{turn}/{action}", path)
        check(auth == "Bearer " + self.owners[turn], f"stale or wrong token: {path}")
        check(time.monotonic() < self.expiry[turn], f"expired: {path}")
        if action == "renew":
            self.expiry[turn] = time.monotonic() + self.lease
            return {"state": "running"}, None
        if action == "history":
            return {"entries": list(events)}, None
        if action == "events":
            check(key == f"journal-{len(events)}", f"unexpected journal position: {key}")
            events.extend(body["events"])
            return {"state": "recorded"}, None
        if action == "steering":
            return {"messages": []}, None
        if action == "context":
            messages = [e for e in events if e["kind"] != "started"]
            return {"state": "ready", "messages": messages}, None
        if action == "model-calls":
            self.models.append((turn, key))
            number = int(key.removeprefix("model-"))
            if number > 1:
                last = json.loads(body["input"])["messages"][-1]
                check(last["role"] == "tool" and last["tool_call_id"] == events[-1]["call_id"]
                      and last["content"] == events[-1]["content"], "model missed result")
            if self.output is not None and number <= self.rounds:
                call = {"name": "bash", "id": f"{turn}-{number}", "arguments": '{"command":"work"}'}
                answer = {"content": "", "tool_calls": [call]}
            else:
                answer = {"content": f"done {turn}", "tool_calls": []}
            return {"output": json.dumps(answer)}, gate
        if action == "release":
            check(key == "release" and body == {}, "wrong release request")
            check(events[-1]["kind"] == "tool_result", "released before recording the tool")
            self.releases.append(turn)
            del self.owners[turn]
            self.queue.append(turn)
            return {"state": "released"}, None
        if action == "finish":
            check(json.loads(body["answer"]) == {"text": f"done {turn}"}, "wrong answer")
            self.finished.append(turn)
            del self.owners[turn]
            return {"state": "done"}, None
        raise AssertionError(f"unexpected {path}: {body}")


class Engine:
    def __init__(self, hub, workers, local):
        self.hub = hub
        self.local = local
        self.name = "turn-workers-" + uuid.uuid4().hex
        settings = {
            "KUMONREN_HUB_URL": hub.url, "KUMONREN_ENGINE_TOKEN": "test-engine",
            "KUMONREN_ENGINE_CONCURRENCY": str(workers), "ERL_FLAGS": "+Q 65536 +S 2:2",
        }
        command = ["./entrypoint.sh", "run"] if local else [
            "docker", "run", "--rm", "--name", self.name, "--network=host", "--memory=512m",
            "-v", f"{SHIPMENT}:/app:ro", "--entrypoint", "/app/entrypoint.sh",
            *[f"--env={key}={value}" for key, value in settings.items()], IMAGE, "run",
        ]
        self.process = subprocess.Popen(
            command, cwd=SHIPMENT, env=os.environ | settings, start_new_session=True,
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        )

    def status(self):
        if self.local:
            text = Path(f"/proc/{self.process.pid}/status").read_text()
        else:
            text = subprocess.check_output(
                ["docker", "exec", self.name, "cat", "/proc/1/status"], text=True, timeout=5,
            )
        fields = dict(line.split(":", 1) for line in text.splitlines())
        check(fields["Name"].strip() == "beam.smp", "entrypoint did not exec BEAM")
        return fields

    def term(self):
        self.status()
        if self.local:
            self.process.send_signal(signal.SIGTERM)
        else:
            subprocess.run(["docker", "kill", "--signal=TERM", self.name], check=True, timeout=5)

    def until(self, holds, what, seconds=6):
        end = time.monotonic() + seconds
        while not holds():
            self.hub.raise_errors()
            check(self.process.poll() is None, f"engine exited before {what}")
            check(time.monotonic() < end, f"timed out waiting for {what}")
            time.sleep(0.01)


@contextmanager
def engine(hub, workers, local):
    previous = len(hub.claims)
    node = Engine(hub, workers, local)
    try:
        # Cold container/VM startup is independent of the step and drain budgets.
        node.until(lambda: len(hub.claims) > previous, "first claim at startup", seconds=20)
        yield node
    except BaseException:
        if node.process.poll() is not None:
            print(node.process.stdout.read().decode(errors="replace"), flush=True)
        raise
    finally:
        if node.process.poll() is None:
            if local:
                os.killpg(node.process.pid, signal.SIGKILL)
            else:
                subprocess.run(["docker", "rm", "-f", node.name], check=True, timeout=10)
        node.process.wait(timeout=10)
        node.process.stdout.close()
