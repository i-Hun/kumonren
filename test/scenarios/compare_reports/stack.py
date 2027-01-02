"""One Kumonren in Compose, started from nothing and removed afterwards."""

import json
import os
import secrets
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
COMPOSE = HERE.parents[2] / "deploy/compose/compose.yaml"
SECRETS = (
    "POSTGRES_PASSWORD", "KUMONREN_TOKEN", "LAUNCHER_TOKEN", "KUMONREN_GATE_TOKEN", "KUMONREN_ENGINE_TOKEN",
    "KUMONREN_TURN_KEY", "KUMONREN_MODEL_KEY", "KUMONREN_MCP_SECRET", "KUMONREN_MCP_SESSION_KEY",
    "KUMONREN_GARAGE_KEY",
)
# A proxy of this computer must not get requests for 127.0.0.1.
HTTP = urllib.request.build_opener(urllib.request.ProxyHandler({}))


class Stack:
    """`settings` are the environment variables of deploy/compose/compose.yaml.

    Secrets that they do not name are random.
    """

    def __init__(self, settings, *, traces=False):
        self.traces = traces
        self.project = "kumonren-traces-" + secrets.token_hex(6) if traces else "kumonren-scenario"
        host = {} if traces else os.environ
        ports = {
            "SCENARIO_HUB_PORT": host.get("SCENARIO_HUB_PORT", "4310"),
            "SCENARIO_PROVIDER_PORT": host.get("SCENARIO_PROVIDER_PORT", "4311"),
        }
        self.settings = {name: secrets.token_hex(32) for name in SECRETS} | ports | settings
        self.hub = f"http://127.0.0.1:{ports['SCENARIO_HUB_PORT']}/api/v1/sessions"
        self.wiremock = f"http://127.0.0.1:{ports['SCENARIO_PROVIDER_PORT']}/__admin"

    def __enter__(self):
        self.files = tempfile.TemporaryDirectory()
        files = Path(self.files.name)
        mappings = files / "mappings"
        mappings.mkdir()
        self.settings["SCENARIO_MAPPINGS"] = str(mappings)
        # Without its own file Compose would read deploy/compose/.env.
        self.env_file = files / "empty.env"
        self.env_file.touch()
        try:
            self.remove()
            self.compose("up", "--build", "--detach", "--wait", "hub", "engine", "provider")
        except BaseException:
            self.__exit__(*sys.exc_info())
            raise
        return self

    def __exit__(self, kind, error, trace):
        try:
            if kind and not self.traces:
                print(self.log_tail(), file=sys.stderr)
            self.remove()
        finally:
            self.files.cleanup()

    def remove(self):
        self.compose("down", "--volumes", "--remove-orphans")

    def compose(self, *arguments, text=None):
        """Runs `docker compose` and returns what it printed."""
        command = [
            "docker", "compose", "--project-name", self.project,
            "--env-file", str(self.env_file),
            "--file", str(COMPOSE), "--file", str(HERE / "compose.yaml"),
        ]
        host = os.environ
        if self.traces:
            command.extend(["--file", str(HERE / "traces.yaml")])
            # No inherited Compose controls, integrations, build secrets or .env.
            host = {key: os.environ[key] for key in ("PATH", "HOME", "XDG_RUNTIME_DIR") if key in os.environ}
        done = subprocess.run(
            [*command, *arguments], env=host | self.settings, input=text, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        )
        if done.returncode:
            detail = "" if self.traces else f":\n{done.stderr}"
            raise RuntimeError(f"docker compose {arguments[0]} failed{detail}")
        return done.stdout

    def logs(self, *services):
        return self.compose("logs", "--no-color", *services)

    def log_tail(self):
        try:
            text = self.compose("logs", "--no-color", "--tail", "50")
        except RuntimeError as error:
            return str(error)
        for name in SECRETS:
            text = text.replace(self.settings[name], f"<{name}>")
        return text

    def rows(self, sql, **variables):
        """The rows of a query. `:'name'` in it is the variable `name`."""
        assignments = [f"--set={name}={value}" for name, value in variables.items()]
        printed = self.compose(
            "exec", "-T", "postgres", "psql", "--username=kumonren", "--dbname=kumonren",
            "--no-psqlrc", "--quiet", "--tuples-only", "--no-align",
            "--set=ON_ERROR_STOP=1", *assignments,
            text=f"select coalesce(json_agg(found), '[]') from ({sql}) found;\n",
        )
        return json.loads(printed)

    def send(self, session, text="Compare the reports"):
        """Sends the first message of a session. A second call is a repeat."""
        return self.hub_call(f"{session}/messages", {"text": text}, {"idempotency-key": "first"})

    def session(self, session):
        return self.hub_call(session)

    def stop(self, session, turn_id):
        return self.hub_call(f"{session}/turns/{turn_id}/stop", {})

    def ended(self, session, seconds):
        """The session when its only turn has ended, or as it is after `seconds`."""
        deadline = time.monotonic() + seconds
        while True:
            found = self.session(session)
            state = found["messages"][0]["turn"]["state"]
            if state not in ("running", "stopping") or time.monotonic() > deadline:
                return found
            time.sleep(0.2)

    def hub_call(self, path, body=None, headers=None):
        token = {"authorization": f"Bearer {self.settings['KUMONREN_TOKEN']}"}
        return call(f"{self.hub}/{path}", body, token | (headers or {}))

    def script_provider(self, mappings):
        """Replaces every reply of the stand-in provider."""
        call(f"{self.wiremock}/mappings/reset", {})
        for mapping in mappings:
            call(f"{self.wiremock}/mappings", mapping)

    def provider_requests(self):
        """The bodies that the stand-in provider got, in their order."""
        journal = call(f"{self.wiremock}/requests")["requests"]
        journal.sort(key=lambda event: event["request"]["loggedDate"])
        return [event["request"]["body"] for event in journal]


def call(url, body=None, headers=None):
    """GET without a body, POST with one. The reply is JSON or empty."""
    request = urllib.request.Request(
        url,
        data=None if body is None else json.dumps(body).encode("utf-8"),
        headers={"content-type": "application/json"} | (headers or {}),
    )
    try:
        with HTTP.open(request, timeout=30) as response:
            text = response.read().decode("utf-8")
    except urllib.error.HTTPError as error:
        reply = error.read().decode("utf-8", "replace")
        raise RuntimeError(f"{url}: HTTP {error.code} {reply}") from error
    return json.loads(text) if text else None
