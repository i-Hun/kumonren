#!/usr/bin/env python3
"""Run a team's emitted inputs on a private Compose project or a throwaway kind cluster."""

import argparse
import errno
import html
import http.client
import ipaddress
import json
import os
from pathlib import Path
import pty
import re
import secrets
import select
import signal
import socket
import ssl
import subprocess
import tempfile
import time
from contextlib import ExitStack
from urllib.parse import urlsplit

from stack import Browser, openssl, same

ROOT = Path(__file__).resolve().parents[3]
COMPOSE = ROOT / "deploy/compose"
CHART = ROOT / "deploy/helm/kumonren"
WIREMOCK = "wiremock/wiremock:3.13.1@sha256:d61e7720f89483fdef5366843b58d1dfd06bcce5828179c9f2f54de5c28354b0"
ADMIN_EMAIL = "operator@example.test"
SUBJECTS = {name: secrets.token_hex(16) for name in ("Admin", "Member")}
CLI = ROOT / "apps/cli"


def run(*args, env=None, given=None, timeout=300, cwd=None, allow_missing_digest=False):
    done = subprocess.run(args, env=env, input=given, text=True, capture_output=True,
                          timeout=timeout, cwd=cwd)
    if done.returncode:
        if allow_missing_digest and re.search(r"content digest \S+ not found", done.stderr):
            return
        # Do not print tool output: interpolation and diagnostics can include credentials.
        raise RuntimeError(f"{args[0]} failed: exit {done.returncode}")
    return done.stdout.strip()


def ports():
    with ExitStack() as cleanup:
        listeners = [cleanup.enter_context(socket.socket()) for _ in range(3)]
        for listener in listeners:
            listener.bind(("0.0.0.0", 0))
        return [listener.getsockname()[1] for listener in listeners]


def until(test, what, timeout=90):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        try:
            if value := test():
                return value
        except (OSError, http.client.HTTPException):
            pass
        time.sleep(0.2)
    raise RuntimeError(f"timed out: {what}")


def stop(process):
    process.terminate()
    try:
        process.wait(timeout=10)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()


def background(cleanup, *args, env=None):
    process = subprocess.Popen(args, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    cleanup.callback(stop, process)


def certificates(root, host):
    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj",
            "/CN=Team setup scenario CA", "-addext", "keyUsage=critical,keyCertSign,cRLSign",
            "-addext", "basicConstraints=critical,CA:TRUE",
            "-keyout", str(root / "ca.key"), "-out", str(root / "ca.crt"))
    openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=localhost",
            "-keyout", str(root / "tls.key"), "-out", str(root / "server.csr"))
    (root / "names").write_text(f"subjectAltName=DNS:localhost,IP:{host}\n")
    openssl("x509", "-req", "-in", str(root / "server.csr"), "-CA", str(root / "ca.crt"),
            "-CAkey", str(root / "ca.key"), "-days", "1", "-extfile", str(root / "names"),
            "-out", str(root / "tls.crt"))
    return ssl.create_default_context(cafile=root / "ca.crt")


class Web:
    def __init__(self, tls, port):
        self.tls, self.port = tls, port

    def connect(self, name):
        return http.client.HTTPSConnection(name, self.port, context=self.tls, timeout=5)


def authorize(browser, hub, issuer, name, address):
    # The fixture must identify the same person in both terminal and browser sign-ins.
    browser.cookies[urlsplit(issuer).hostname] = {"name": name, "subject": SUBJECTS[name]}
    start = browser.open(address)
    same(start.status, 303, "start company login")
    assert start.location.startswith(issuer + "/authorize?")
    page = browser.open(start.location)
    same(page.status, 200, "provider authorization screen")
    callback = html.unescape(re.search(r'href="([^\"]+code=[^\"]+)"', page.text)[1])
    assert callback.startswith(hub + "/auth/callback?")
    return browser.open(callback)


def login(web, hub, issuer, name):
    browser = Browser(web)
    callback = authorize(browser, hub, issuer, name, hub + "/login/company")
    same(callback.status, 303, "authorization-code callback")
    me = browser.open(hub + "/api/v1/me")
    same(me.status, 200, "session from real sign-in")
    return browser, json.loads(me.text)


def verify_in_terminal(cli, env, web, hub, issuer, name):
    pid, terminal = pty.fork()
    if pid == 0:
        try:
            os.chdir(CLI)
            os.execvpe(cli[0], [*cli, "setup", "verify", "--team", hub], env | {"TERM": "xterm"})
        finally:
            os._exit(127)

    reaped = False
    transcript = bytearray()
    deadline = time.monotonic() + 30

    def read_terminal():
        remaining = deadline - time.monotonic()
        if remaining <= 0 or not select.select([terminal], [], [], remaining)[0]:
            raise RuntimeError("timed out waiting for setup verify terminal")
        try:
            chunk = os.read(terminal, 4096)
        except OSError as error:
            if error.errno != errno.EIO:  # Linux PTY closes when the child exits.
                raise
            return False
        transcript.extend(chunk)
        return bool(chunk)

    try:
        prompt = b"Paste the verification code from the page (hidden): "
        while prompt not in transcript:
            assert read_terminal(), "setup verify exited without offering a hidden prompt"
        addresses = re.findall(rb"https://[^\s<>]+/login/terminal\?setup_verify=[^\s<>]+",
                               transcript)
        assert len(addresses) == 1, "expected one terminal verification URL"
        address = addresses[0].decode("ascii")
        assert address.startswith(hub + "/login/terminal?setup_verify="), "wrong sign-in origin"
        browser = Browser(web)
        callback = authorize(browser, hub, issuer, name, address)
        same(callback.status, 200, "terminal authorization-code callback")
        assert "__Host-kumonren" not in browser.cookies[urlsplit(hub).hostname], (
            "terminal callback installed a browser session")
        lines = callback.text.splitlines()
        assert len(lines) > 2 and lines[2].strip(), "terminal callback did not show a proof"
        proof = lines[2].strip().encode("ascii")
        same(os.write(terminal, proof + b"\r"), len(proof) + 1, "paste the verification code")
        while read_terminal():
            pass
        _, status = os.waitpid(pid, 0)
        reaped = True
        assert proof not in transcript, "setup verify echoed the verification code"
        return os.waitstatus_to_exitcode(status), bytes(transcript)
    finally:
        os.close(terminal)
        if not reaped:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)


def verify_setup(cli, env, client, output, web, hub, issuer):
    def snapshot(path):
        info = path.stat()
        return path.read_bytes(), info.st_mode & 0o777, info.st_mtime_ns

    status_path = output / "status.json"
    status = snapshot(status_path)
    same(json.loads(status[0])["not_checked"], ["sign_in"], "generation-time sign-in status")
    verified = b"Verified: OpenID Connect sign-in"
    code, transcript = verify_in_terminal(cli, env, web, hub, issuer, "Admin")
    same(code, 0, "the administrator verified team sign-in")
    assert verified in transcript, "setup verify did not report administrator success"
    saved = snapshot(client)
    same(saved[1], 0o600, "the verified session is private")

    def check_unchanged():
        for arguments in ((), ("--output", str(output))):
            report = run(*cli, "setup", "check", *arguments, env=env, cwd=CLI)
            assert "Not checked by setup:" in report and "OIDC client secret" in report
        assert snapshot(client) == saved, "saved administrator credentials changed"
        assert snapshot(status_path) == status, "generation-time setup status changed"

    check_unchanged()
    code, transcript = verify_in_terminal(cli, env, web, hub, issuer, "Member")
    assert code > 0 and verified not in transcript, "non-admin verification was not rejected"
    check_unchanged()


def signed_in_turn(web, hub, issuer):
    admin, identity = login(web, hub, issuer, "Admin")
    same(identity["administrator"], True, "signed verified-email administrator")
    status_path = hub + "/api/v1/setup/status"
    status = admin.open(status_path)
    same(status.status, 200, "team status for the administrator")
    same(json.loads(status.text)["skipped"], ["chat", "public_address"], "skipped steps")
    assert json.loads(status.text)["not_checked"] == ["sign_in"]
    member, identity = login(web, hub, issuer, "Member")
    same(identity["administrator"], False, "admitted member is not the administrator")
    same(identity["setup_available"], False, "no personal model setup")
    same(member.open(status_path).status, 403, "non-admin cannot see team setup status")
    session = hub + "/api/v1/sessions/team-setup"
    accepted = member.send("POST", session + "/messages", json.dumps({"text": "Say hello."}),
                           {"x-form-key": identity["form_key"], "idempotency-key": "first-turn",
                            "content-type": "application/json"})
    same(accepted.status, 202, "the admitted member can send a message immediately")
    sequence = json.loads(accepted.text)["sequence"]

    def reply():
        conversation = member.open(session)
        same(conversation.status, 200, "the admitted member can read their turn")
        data = json.loads(conversation.text)
        turn = next((message["turn"] for message in data["messages"]
                     if message["sequence"] == sequence), None)
        if turn and turn["state"] == "failed":
            raise RuntimeError(f"agent turn failed: {turn['code']}")
        if turn and turn["state"] == "done":
            same(turn["models"], ["stand-in"], "the deployment's discovered model was used")
            same(json.loads(turn["answer"])["text"], "ok", "the stand-in reply was delivered")
            return True
        return False

    until(reply, "agent completed the accepted turn")


def compose_network(value):
    try:
        network = ipaddress.IPv4Network(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError("expected an unused IPv4 /25 subnet") from error
    if network.prefixlen != 25:
        raise argparse.ArgumentTypeError("expected an unused IPv4 /25 subnet")
    return network


def compose(cleanup, root, name, output, env, network):
    # Match team-up.sh: only the emitted file supplies Compose settings.
    kept = ("PATH", "HOME", "XDG_RUNTIME_DIR", "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY",
            "ALL_PROXY", "http_proxy", "https_proxy", "no_proxy", "all_proxy")
    env = {key: value for key, value in env.items() if key in kept or key.startswith("DOCKER_")}
    # For a text-only fixture, no launcher/OpenShell service is needed. In
    # particular, do not mount the base deployment's host-wide OpenShell state.
    fixture = root / "text-only.yaml"
    overlay = "services:\n  hub:\n    environment:\n      KUMONREN_LAUNCHER_URL: !reset null\n"
    if network is not None:
        names = ("default", "openshell", "objects", "database", "engine", "mcp", "web", "web-out")
        overlay += "networks:\n" + "".join(
            f"  {alias}:\n    ipam:\n      config:\n        - subnet: {subnet}\n"
            for alias, subnet in zip(names, network.subnets(new_prefix=28), strict=True))
    fixture.write_text(overlay)
    args = ("docker", "compose", "--project-name", name, "--project-directory", str(COMPOSE),
            "--env-file", str(output / "compose.env"), "-f", str(COMPOSE / "compose.yaml"),
            "-f", str(COMPOSE / "team.yaml"), "-f", str(fixture))
    cleanup.callback(run, *args, "down", "-v", "--remove-orphans", env=env)
    run(*args, "up", "--pull", "never", "--no-build", "--detach", "--wait", "hub", "engine", env=env)


def cluster(cleanup, root, name, output, env, hub_port, node):
    # No global kubeconfig, default context, shared namespace, or fixed cluster name.
    config = str(root / "kubeconfig")
    context = "kind-" + name
    run("docker", "image", "inspect", node, env=env)
    cleanup.callback(run, "kind", "delete", "cluster", "--name", name, "--kubeconfig", config, env=env)
    run("kind", "create", "cluster", "--name", name, "--image", node, "--kubeconfig", config, env=env)
    values = json.loads((output / "values.json").read_text())
    images = [values["images"][part] for part in ("hub", "engine", "migrate")]
    run("kind", "load", "docker-image", "--name", name, *images, env=env)
    # Garage is pulled by its pinned manifest. PostgreSQL can also be pulled
    # by the node if kind cannot import all platforms from the local cache.
    run("kind", "load", "docker-image", "--name", name, "postgres:18-alpine",
        env=env, allow_missing_digest=True)
    kubectl = ("kubectl", "--kubeconfig", config, "--context", context, "--namespace", name)
    run(*kubectl, "create", "namespace", name, env=env)
    credentials = [("postgres", {"POSTGRES_PASSWORD": env["TEAM_TEST_DB_PASSWORD"]}),
                   ("garage", {"KEY": env["TEAM_TEST_GARAGE_KEY"]})]
    run(*kubectl, "create", "-f", "-", given=json.dumps({
        "apiVersion": "v1", "kind": "List", "items": [
            {"apiVersion": "v1", "kind": "Secret", "metadata": {"name": secret}, "stringData": data}
            for secret, data in credentials]}), env=env)
    for manifest in ("postgres", "garage"):
        run(*kubectl, "create", "-f", str(ROOT / f"deploy/kind/{manifest}.yaml"), env=env)
        run(*kubectl, "rollout", "status", f"deployment/{manifest}", "--timeout=120s", env=env)
    for filename in ("secret.json", "ca.json"):
        run(*kubectl, "create", "-f", str(output / filename), env=env)
    run("helm", "--kubeconfig", config, "--kube-context", context, "--namespace", name,
        "install", name, str(CHART), "-f", str(output / "values.json"),
        "--set", "images.pullPolicy=Never", "--wait", "--timeout=4m", env=env)
    background(cleanup, *kubectl, "port-forward", f"svc/{name}-hub", f"{hub_port}:4000", env=env)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=("compose", "helm"))
    parser.add_argument("--version", required=True, help="preloaded Kumonren image tag")
    parser.add_argument("--registry", default="ghcr.io/i-hun", help="preloaded application image prefix")
    parser.add_argument("--kind-node", help="preloaded kind node image, required with helm")
    parser.add_argument("--compose-network", type=compose_network,
                        help="unused IPv4 /25 to split across the Compose project's networks")
    args = parser.parse_args()
    if args.target == "helm" and not args.kind_node:
        parser.error("--kind-node is required with helm")
    if args.target != "compose" and args.compose_network is not None:
        parser.error("--compose-network is only for compose")
    try:
        run("docker", "info", timeout=10)
    except RuntimeError as error:
        parser.exit(1, f"Docker is required: {error}\n")
    env = {key: value for key, value in os.environ.items()
           if not key.startswith(("KUMONREN_", "COMPOSE_"))
           and key not in ("DATABASE_URL", "DATABASE_DIRECT_URL")}
    host = run("docker", "network", "inspect", "bridge", "--format",
               "{{(index .IPAM.Config 0).Gateway}}", env=env)
    name = "team-setup-" + secrets.token_hex(6)
    hub_port, tls_port, model_port = ports()
    hub = f"https://localhost:{tls_port}"
    issuer = f"https://{host}:{tls_port}"
    with tempfile.TemporaryDirectory() as temp, ExitStack() as cleanup:
        root = Path(temp)
        tls = certificates(root, host)
        web = Web(tls, tls_port)
        password, garage_key, oidc_secret = (secrets.token_hex(32) for _ in range(3))
        output = root / "plan"
        background(cleanup, "node", str(ROOT / "kumonren-ui/e2e/company.ts"), env=env | {
            "BIND": "0.0.0.0", "HUB_HOST": "127.0.0.1", "PORT": str(hub_port),
            "TEAM_TEST_PORT": str(tls_port), "TEAM_TEST_ADMIN_EMAIL": ADMIN_EMAIL,
            "KUMONREN_PUBLIC_URL": hub, "KUMONREN_OIDC_ISSUER": issuer,
            "KUMONREN_OIDC_CLIENT_SECRET": oidc_secret, "KUMONREN_MCP_CERTIFICATES": temp,
        })
        until(lambda: Browser(web).open(issuer + "/.well-known/openid-configuration").status == 200,
              "OIDC discovery", 10)
        run("docker", "run", "--detach", "--pull", "never", "--name", name + "-model",
            "-p", f"{host}:{model_port}:8080", "-v",
            f"{ROOT}/deploy/install/scenario:/home/wiremock/mappings:ro", WIREMOCK, env=env)
        cleanup.callback(run, "docker", "rm", "-f", name + "-model", env=env)

        def model_ready():
            with_server = http.client.HTTPConnection(host, model_port, timeout=2)
            try:
                with_server.request("GET", "/__admin/health")
                return with_server.getresponse().status == 200
            finally:
                with_server.close()

        until(model_ready, "stand-in model", 30)
        wizard = env | {
            "KUMONREN_PUBLIC_URL": hub, "KUMONREN_OIDC_ISSUER": issuer,
            "KUMONREN_OIDC_CLIENT_ID": "kumonren", "KUMONREN_FIRST_ADMINISTRATOR_EMAIL": ADMIN_EMAIL,
            "KUMONREN_OIDC_CLIENT_SECRET": oidc_secret, "KUMONREN_ADMISSION": "everybody",
            "KUMONREN_MODEL_URL": f"http://{host}:{model_port}/v1", "KUMONREN_INPUT_PRICE": "1000000",
            "KUMONREN_OUTPUT_PRICE": "1000000", "KUMONREN_BUDGET_MICRO": "1000000",
            "KUMONREN_TURN_LIMIT_MICRO": "100000", "KUMONREN_CA_FILE": str(root / "ca.crt"),
            "KUMONREN_VERSION": args.version, "KUMONREN_REGISTRY": args.registry,
            "KUMONREN_PORT": str(hub_port), "KUMONREN_CONFIG": str(root / "no-client"),
        }
        if args.target == "helm":
            wizard.update({"DATABASE_URL": f"postgres://kumonren:{password}@postgres:5432/kumonren",
                           "KUMONREN_S3_URL": "http://garage:3900", "KUMONREN_S3_REGION": "garage",
                           "KUMONREN_S3_BUCKET": "kumonren", "KUMONREN_S3_SECRET_KEY": garage_key,
                           "KUMONREN_S3_ACCESS_KEY": "GK6b756d6f6e72656e2d67617261676531"})
        run("gleam", "build", "--warnings-as-errors", env=env, cwd=CLI)
        cli = ["erl", "-noshell", "-pa", *sorted(
            str(path) for path in CLI.glob("build/dev/erlang/*/ebin")),
            "-eval", "application:ensure_all_started(cli), cli:main().", "-extra"]
        instructions = run(*cli, "setup", "--team", "--non-interactive",
                           "--target", args.target, "--output", str(output), env=wizard, cwd=CLI)
        assert f"kumonren setup verify --team {hub}" in instructions, (
            "generated instructions omit the team sign-in verification command")
        if args.target == "compose":
            compose(cleanup, root, name, output, env, args.compose_network)
        else:
            cluster(cleanup, root, name, output, env | {"TEAM_TEST_DB_PASSWORD": password,
                    "TEAM_TEST_GARAGE_KEY": garage_key}, hub_port, args.kind_node)
        until(lambda: Browser(web).open(hub + "/healthz").status == 200, "HTTPS hub")
        client = root / "verified-client.json"
        verify_setup(cli, env | {"KUMONREN_CONFIG": str(client),
                                 "KUMONREN_CA_FILE": str(root / "ca.crt")},
                     client, output, web, hub, issuer)
        signed_in_turn(web, hub, issuer)
    print(f"{args.target}: verified administrator, admitted user, and completed model turn")


if __name__ == "__main__":
    main()
