"""One Kumonren in Compose for the comparison, beside any other on this computer."""

import importlib.util
import os
import secrets
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPOSITORY = HERE.parents[2]
DEPLOY = REPOSITORY / "deploy/compose"
IMAGE = "kumonren-sandbox"
PROJECT = NETWORK = LABEL = "kumonren-compare"
DATA = "/var/lib/kumonren-compare-openshell"
HUB, LAUNCHER = "http://127.0.0.1:4320", "http://127.0.0.1:4321"
PORT = ("17670", "17690")
FOLDER = ("/var/lib/kumonren-openshell", DATA)
RENDERED = {
    "compose.yaml": (PORT, FOLDER),
    "openshell/gateway.toml": (PORT, FOLDER, ('sandbox_label = "kumonren"', f'sandbox_label = "{LABEL}"')),
}
SETTINGS = {
    "SANDBOX_HOSTS": "",
    "SANDBOX_IDLE_SECONDS": "1800",
    "KUMONREN_MODEL": "deepseek-flash",
    "KUMONREN_MODEL_URL": "http://meter-kumonren:8080/v1",
    "KUMONREN_MODEL_TIMEOUT_SECONDS": "200",
    "KUMONREN_CLAIM_SECONDS": "30",
    "KUMONREN_PRICE_VERSION": "deepseek-2026-12-22",
    "KUMONREN_INPUT_PRICE": "150000",
    "KUMONREN_OUTPUT_PRICE": "600000",
    "KUMONREN_MAX_OUTPUT_TOKENS": "16384",
    "KUMONREN_CONTEXT_TOKENS": "200000",
    "KUMONREN_TURN_REQUEST_LIMIT": "60",
    # Much more than the meter allows, on purpose. Before a call Kumonren counts a
    # byte as a token, and it has no price for cached input, so its own limit
    # would stop a task earlier than the limit that both agents share.
    "KUMONREN_BUDGET_MICRO": "100000000",
    "KUMONREN_TURN_LIMIT_MICRO": "20000000",
}


def sibling():
    """compare_reports/stack.py. It has the name of this file, so it is loaded by its path."""
    path = HERE.parent / "compare_reports/stack.py"
    specification = importlib.util.spec_from_file_location("compare_reports_stack", path)
    module = importlib.util.module_from_spec(specification)
    specification.loader.exec_module(module)
    return module


reports = sibling()


def docker(*arguments, text=None, seconds=None, env=None):
    """Runs `docker` and returns what it printed."""
    done = subprocess.run(
        ["docker", *arguments], input=text, text=True, capture_output=True, timeout=seconds, env=env)
    if done.returncode:
        raise RuntimeError(f"docker {arguments[0]} failed with exit code {done.returncode}")
    return done.stdout


def build_image():
    """The sandbox image, as deploy/compose/up.sh builds it."""
    docker("build", "--file", str(REPOSITORY / "deploy/sandbox.Dockerfile"), "--tag", IMAGE, str(REPOSITORY))


def render(name, folder):
    """A copy of a file of deploy/compose with the names and ports of this project."""
    text = (DEPLOY / name).read_text(encoding="utf-8")
    for old, new in RENDERED[name]:
        if old not in text:
            raise RuntimeError(f"{name} does not have {old} any more, so this project could touch another Kumonren")
        text = text.replace(old, new)
    path = Path(folder) / Path(name).name
    path.write_text(text, encoding="utf-8")
    return path


def labelled(*listing):
    """What `docker ... ls` lists with our sandbox label, under any key.

    OpenShell chooses the key, gateway.toml only the value. The labels of Compose
    are left out: `down` takes care of those.
    """
    found = []
    for line in docker(*listing).splitlines():
        name, _, labels = line.partition("\t")
        parts = [label.partition("=") for label in labels.split(",")]
        if any(value == LABEL and not key.startswith("com.docker.") for key, _, value in parts):
            found.append(name)
    return found


class Stack(reports.Stack):
    """Sessions, logs and rows work as in compare_reports."""

    def __init__(self, profile):
        self.settings = {name: secrets.token_hex(32) for name in reports.SECRETS} | SETTINGS
        self.settings["KUMONREN_MODEL_PROFILE"] = profile
        self.hub = f"{HUB}/api/v1/sessions"

    def __enter__(self):
        self.files = tempfile.TemporaryDirectory()
        try:
            self.env_file = Path(self.files.name) / "empty.env"
            self.env_file.touch()
            self.rendered = render("compose.yaml", self.files.name)
            self.settings["COMPARE_GATEWAY"] = str(render("openshell/gateway.toml", self.files.name))
            self.remove()
            self.compose("up", "--build", "--detach", "--wait", "hub", "engine", "launcher")
        except BaseException:
            self.__exit__(*sys.exc_info())
            raise
        return self

    def compose(self, *arguments, text=None):
        command = [
            "docker", "compose", "--project-name", PROJECT, "--project-directory", str(DEPLOY),
            "--env-file", str(self.env_file), "--file", str(self.rendered),
            "--file", str(HERE / "compose.yaml"), *arguments,
        ]
        done = subprocess.run(
            command, env=os.environ | self.settings, input=text, text=True, capture_output=True)
        if done.returncode:
            raise RuntimeError(f"docker compose {arguments[0]} failed with exit code {done.returncode}")
        return done.stdout

    def remove(self):
        """The project first: a running OpenShell could start its sandboxes again."""
        super().remove()
        containers = labelled("ps", "--all", "--no-trunc", "--format", "{{.ID}}\t{{.Labels}}")
        mounted = set()
        if containers:
            volumes = '{{range .Mounts}}{{if eq .Type "volume"}}{{println .Name}}{{end}}{{end}}'
            mounted = set(docker("inspect", "--format", volumes, *containers).split())
            docker("rm", "--force", "--volumes", *containers)
        ours = labelled("volume", "ls", "--format", "{{.Name}}\t{{.Labels}}")
        if ours:
            docker("volume", "rm", "--force", *ours)
        left = mounted.intersection(docker("volume", "ls", "--quiet").split())
        if left:
            # Without our label they may belong to another Kumonren too.
            print(f"volumes without the label {LABEL} are left: {' '.join(sorted(left))}", file=sys.stderr)
        # The files belong to root, so a container removes them.
        docker("run", "--rm", "--user", "0", "--network", "none", "--volume", "/var/lib:/host", IMAGE,
               "rm", "-rf", f"/host/{Path(DATA).name}")
