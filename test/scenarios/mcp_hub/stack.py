"""The hub, agentgateway, a provider and counting MCP servers in Compose. The
scenario takes the place of the engine until `start_engine`."""

import http.client
import json
import os
import secrets
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
COMPOSE = HERE.parents[2] / "deploy/compose/compose.yaml"
PORTS = {name: int(os.environ.get(name, default)) for name, default in (
    ("SCENARIO_HUB_PORT", "4330"), ("SCENARIO_GATEWAY_PORT", "4331"),
    ("SCENARIO_SERVERS_PORT", "4332"), ("SCENARIO_CHANNEL_PORT", "4333"),
    ("SCENARIO_PROVIDER_PORT", "4334"))}
SECRETS = (
    "POSTGRES_PASSWORD", "KUMONREN_TOKEN", "LAUNCHER_TOKEN", "KUMONREN_GATE_TOKEN", "KUMONREN_ENGINE_TOKEN",
    "KUMONREN_TURN_KEY", "KUMONREN_MODEL_KEY", "KUMONREN_MCP_SECRET",
    "KUMONREN_MCP_SESSION_KEY", "KUMONREN_GARAGE_KEY",
)
# Set only by the step that changes the secret of the keys.
PREVIOUS = "KUMONREN_MCP_SECRET_PREVIOUS"
MODEL = {
    "KUMONREN_MODEL": "unused", "KUMONREN_MODEL_PROFILE": "guided",
    "KUMONREN_PRICE_VERSION": "unused",
    "KUMONREN_INPUT_PRICE": "1", "KUMONREN_OUTPUT_PRICE": "1",
    "KUMONREN_MAX_OUTPUT_TOKENS": "1000", "KUMONREN_CONTEXT_TOKENS": "32000",
    "KUMONREN_MODEL_URL": "http://provider:8080/v1", "KUMONREN_MODEL_TIMEOUT_SECONDS": "20",
    # The scenario renews no claim.
    "KUMONREN_CLAIM_SECONDS": "900", "KUMONREN_BUDGET_MICRO": "1000",
    "KUMONREN_TURN_LIMIT_MICRO": "100", "KUMONREN_TURN_REQUEST_LIMIT": "4",
    # Most checks are about calls that a person has to allow.
    "KUMONREN_AUTONOMY": "read",
}


def check(holds, message):
    if not holds:
        raise AssertionError(message)


def same(found, wanted, what):
    check(found == wanted, f"{what}: found {found!r}, expected {wanted!r}")


def until(holds, what, seconds=30):
    deadline = time.monotonic() + seconds
    while not holds():
        check(time.monotonic() < deadline, f"no {what} after {seconds} s")
        time.sleep(0.2)


def ask(port, method, path, body=None, headers=None, timeout=60):
    """Status and text. The text of a stream of events is its last one."""
    connection = http.client.HTTPConnection("127.0.0.1", PORTS[port], timeout=timeout)
    try:
        text = None if body is None else json.dumps(body)
        connection.request(method, path, text, {"content-type": "application/json",
                                                **(headers or {})})
        reply = connection.getresponse()
        read = reply.read().decode()
    finally:
        connection.close()
    events = [line[5:].strip() for line in read.splitlines() if line.startswith("data:")]
    return reply.status, events[-1] if events else read


class Stack:
    """`over` is the file that is laid over the one of deploy/compose. It finds
    `texts`, names and contents, in the directory SCENARIO_FILES."""

    def __init__(self, over="compose.yaml", services=("hub", "mcp-servers", "provider"),
                 texts=()):
        self.project = "kumonren-mcp-hub"
        self.compose_files = (COMPOSE, HERE / over)
        self.operator_host = "hub"
        self.services, self.texts = services, texts
        self.settings = {name: secrets.token_hex(32) for name in SECRETS} | MODEL
        self.settings |= {name: str(port) for name, port in PORTS.items()}

    def __enter__(self):
        self.directory = tempfile.TemporaryDirectory()
        self.files = Path(self.directory.name)
        self.files.chmod(0o755)
        # Without its own file Compose would read deploy/compose/.env.
        (self.files / "empty.env").touch()
        for name, text in self.texts:
            (self.files / name).write_text(text)
            (self.files / name).chmod(0o644)
        self.settings["SCENARIO_FILES"] = str(self.files)
        try:
            self.remove()
            if "hub-a" in self.services:
                # Keep the cold engine build outside the election under test.
                self.compose("build", "engine")
            self.compose("up", "--build", "--detach", "--wait", *self.services)
            self.compose("up", "--detach", "mcp-gateway")
            until(self.gateway_answers, "gateway")
        except BaseException:
            self.__exit__(*sys.exc_info())
            raise
        return self

    def __exit__(self, kind, error, trace):
        try:
            if kind:
                print(self.hidden(self.compose("logs", "--no-color", "--tail", "80")),
                      file=sys.stderr)
            self.remove()
        finally:
            self.directory.cleanup()

    def remove(self):
        self.compose("down", "--volumes", "--remove-orphans")

    def environment(self):
        return os.environ | self.settings

    def compose(self, *arguments, text=None):
        command = [
            "docker", "compose", "--project-name", self.project,
            "--env-file", str(self.files / "empty.env"),
            *(part for path in self.compose_files for part in ("--file", str(path))), *arguments,
        ]
        done = subprocess.run(command, env=self.environment(), input=text, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if done.returncode:
            raise RuntimeError(f"docker compose {arguments[0]} failed:\n{self.hidden(done.stderr)}")
        return done.stdout

    def hidden(self, text):
        for name in (*SECRETS, PREVIOUS):
            if value := self.settings.get(name):
                text = text.replace(value, f"<{name}>")
        return text

    def gateway_answers(self):
        """Whether it is up: it refuses a call without a token."""
        try:
            return ask("SCENARIO_GATEWAY_PORT", "POST", "/mcp", {})[0] == 401
        except OSError:
            return False

    def operator(self, *arguments, text=None):
        return self.compose("exec", "-T", self.operator_host, "/app/entrypoint.sh", "run", "server",
                            *arguments, text=text)

    def stop_hub(self):
        self.compose("kill", "hub")

    def start_hub(self):
        # Without the services before it, which would write its certificates again.
        self.compose("up", "--detach", "--no-deps", "--wait", "hub")

    def change_secret(self):
        """Starts the hub with a new secret for the keys, and the last one beside it."""
        self.settings[PREVIOUS] = self.settings["KUMONREN_MCP_SECRET"]
        self.settings["KUMONREN_MCP_SECRET"] = secrets.token_hex(32)
        self.start_hub()

    def forget_previous_secret(self):
        del self.settings[PREVIOUS]
        self.start_hub()

    def start_engine(self):
        self.compose("up", "--build", "--detach", "--no-deps", "engine")

    def pause_hub(self):
        self.compose("pause", "hub")

    def resume_hub(self):
        self.compose("unpause", "hub")

    def give_certificates(self, side, directory):
        """Puts these files in the place of those of `hub` or `gateway` and starts
        it again."""
        self.compose("run", "--rm", "--no-deps", "--volume", f"{directory}:/other:ro",
                     "--entrypoint", "sh", "mcp-certificates", "-c",
                     f"install -o 10001 -m 0400 /other/* /{side}/")
        self.compose("restart", {"hub": "hub", "gateway": "mcp-gateway"}[side])
        self.start_hub()
        until(self.gateway_answers, "gateway")

    def loads(self):
        """How often the gateway has read its configuration."""
        return self.compose("logs", "--no-log-prefix", "mcp-gateway").count("loaded config from")
