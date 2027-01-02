"""Exercise the team setup client without a hub, with real TLS and HTTP."""

import errno
import http.server
import json
import os
import pty
import select
import ssl
import stat
import subprocess
import tempfile
import threading
import unittest
from pathlib import Path

from stack import openssl

ROOT = Path(__file__).resolve().parents[3]


class Provider(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def answer(self, status, body):
        payload = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        origin = self.server.origin
        self.server.seen.append(("GET", self.path, self.headers.get("Authorization")))
        if self.path == "/.well-known/openid-configuration":
            issuer = self.server.discovery_issuer or origin
            self.answer(200, {"issuer": issuer, "authorization_endpoint": origin + "/authorize",
                              "token_endpoint": origin + "/token", "jwks_uri": origin + "/keys"})
        elif self.path == "/v1/models":
            self.answer(200, {"data": [{"id": "stand-in"}]})
        elif self.path == "/healthz":
            self.answer(200, {})
        elif self.path == "/api/v1/sign-in":
            self.answer(200, self.server.ways)
        elif self.path == "/api/v1/me":
            if self.headers.get("Cookie") == "__Host-kumonren=browser-code":
                self.answer(200, {"form_key": "form"})
            else:
                self.answer(401, {"error": "not_signed_in"})
        elif self.path == "/api/v1/setup/status":
            if self.headers.get("Cookie") != "__Host-kumonren=browser-code":
                self.answer(401, {"error": "not_signed_in"})
            elif self.server.non_admin:
                self.answer(403, {"error": "forbidden"})
            else:
                proof = self.headers.get("X-Kumonren-Setup-Verification", "")
                self.answer(200, {"skipped": ["chat"], "not_checked": [] if proof else ["sign_in"]})
        else:
            self.answer(404, {})

    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        self.server.seen.append(("POST", self.path, self.headers.get("Authorization")))
        if self.server.redirect:
            self.send_response(307)
            self.send_header("Location", self.server.origin + "/unexpected")
            self.send_header("Content-Length", "0")
            self.end_headers()
        else:
            self.answer(200, {"choices": [{"message": {"role": "assistant", "content": "Ready"},
                                           "finish_reason": "stop"}],
                              "usage": {"prompt_tokens": 10, "completion_tokens": 1}})


class TeamSetup(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.cli_dir = ROOT / "apps/cli"
        subprocess.run(["gleam", "build", "--warnings-as-errors"], cwd=cls.cli_dir,
                       check=True, capture_output=True, timeout=180)
        cls.erl = ["erl", "-noshell", "-pa", *sorted(
            str(path) for path in cls.cli_dir.glob("build/dev/erlang/*/ebin")),
            "-eval", "application:ensure_all_started(cli), cli:main().", "-extra"]
        cls.directory = tempfile.TemporaryDirectory()
        cls.root = Path(cls.directory.name)
        cls.certificate = cls.root / "ca.pem"
        key, ca_key = cls.root / "server.key", cls.root / "ca.key"
        csr, cert, names = (cls.root / name for name in ("server.csr", "server.crt", "names"))
        openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj",
                "/CN=team setup test CA", "-addext", "keyUsage=critical,keyCertSign,cRLSign",
                "-keyout", str(ca_key), "-out", str(cls.certificate))
        openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=localhost",
                "-keyout", str(key), "-out", str(csr))
        names.write_text("subjectAltName=DNS:localhost\n")
        openssl("x509", "-req", "-in", str(csr), "-CA", str(cls.certificate),
                "-CAkey", str(ca_key), "-days", "1", "-extfile", str(names), "-out", str(cert))
        cls.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Provider)
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(cert, key)
        cls.server.socket = tls.wrap_socket(cls.server.socket, server_side=True)
        cls.server.origin = f"https://localhost:{cls.server.server_port}"
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join()
        cls.directory.cleanup()

    def setUp(self):
        self.server.seen = []
        self.server.redirect = False
        self.server.discovery_issuer = None
        self.server.ways = {"kind": "company", "terminal_path": "/login/terminal"}
        self.server.non_admin = False
        self.output = self.root / self._testMethodName
        self.key = "test-$model#key"
        self.oidc_secret = "test-'oidc-$secret#\"\\"
        key_file = self.root / "model-key"
        key_file.write_text(self.key + "\n")
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("KUMONREN_")}
        self.env.update({
            "KUMONREN_CONFIG": str(self.root / "no-login.json"),
            "KUMONREN_PUBLIC_URL": "https://team.example.test",
            "KUMONREN_OIDC_ISSUER": self.server.origin,
            "KUMONREN_OIDC_CLIENT_ID": "team-client",
            "KUMONREN_OIDC_CLIENT_SECRET": self.oidc_secret,
            "KUMONREN_FIRST_ADMINISTRATOR_EMAIL": "admin@example.test",
            "KUMONREN_ADMISSION": "approval",
            "KUMONREN_MODEL_URL": self.server.origin + "/v1",
            "KUMONREN_MODEL_KEY_FILE": str(key_file),
            "KUMONREN_CA_FILE": str(self.certificate),
            "KUMONREN_INPUT_PRICE": "1000000",
            "KUMONREN_OUTPUT_PRICE": "1000000",
            "KUMONREN_BUDGET_MICRO": "1000000",
            "KUMONREN_TURN_LIMIT_MICRO": "10000",
            "KUMONREN_REGISTRY": "registry.example.test/kumonren",
            "KUMONREN_VERSION": "test-1",
            "KUMONREN_IMAGE_MIRROR": "registry.example.test/mirror",
            "DATABASE_URL": "postgres://operator:db-password@db.example.test/team",
            "KUMONREN_S3_URL": "https://bucket.example.test",
            "KUMONREN_S3_REGION": "test-region",
            "KUMONREN_S3_BUCKET": "team",
            "KUMONREN_S3_ACCESS_KEY": "test-access",
            "KUMONREN_S3_SECRET_KEY": "test-bucket-secret",
        })

    def cli(self, *args):
        done = subprocess.run([*self.erl, "setup", *args], cwd=self.cli_dir,
                              env=self.env, capture_output=True, text=True, timeout=15)
        logs = done.stdout + done.stderr
        self.assertTrue(self.key not in logs and self.oidc_secret not in logs,
                        "the client printed a credential")
        return done.returncode, logs

    def setup(self, target):
        return self.cli("--team", "--target", target, "--output", str(self.output),
                        "--non-interactive")

    def test_offline_helm_and_read_only_check(self):
        code, logs = self.setup("helm")
        self.assertEqual(code, 0, logs)
        self.assertIn("kumonren setup verify --team https://team.example.test", logs)
        expected = [("GET", "/.well-known/openid-configuration", None),
                    ("GET", "/v1/models", "Bearer " + self.key),
                    ("POST", "/v1/chat/completions", "Bearer " + self.key)]
        self.assertTrue(self.server.seen == expected, "unexpected requests or authentication")
        self.assertEqual(stat.S_IMODE(self.output.stat().st_mode), 0o700)
        values = json.loads((self.output / "values.json").read_text())
        self.assertEqual(values["hub"]["signIn"]["firstAdministratorEmail"], "admin@example.test")
        self.assertTrue(self.key not in json.dumps(values), "values contain a credential")
        helm = subprocess.run(
            ["helm", "template", "team", str(ROOT / "deploy/helm/kumonren"), "--kube-version",
             "1.32.0", "--show-only", "templates/hub.yaml",
             "-f", str(self.output / "values.json")],
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(helm.returncode, 0, "Helm could not render its generated values")
        self.assertIn('value: "admin@example.test"', helm.stdout)
        self.assertIn('configMap: {name: "kumonren-ca"}', helm.stdout)
        self.assertTrue(self.key not in helm.stdout and self.oidc_secret not in helm.stdout,
                        "rendered values contain a credential")
        secret = self.output / "secret.json"
        self.assertEqual(stat.S_IMODE(secret.stat().st_mode), 0o600)
        inputs = json.loads(secret.read_text())["stringData"]
        self.assertTrue(inputs["KUMONREN_OIDC_CLIENT_SECRET"] == self.oidc_secret,
                        "OIDC credential changed")
        self.assertTrue(inputs["KUMONREN_MODEL_KEY"] == self.key, "model credential changed")
        self.assertEqual(inputs["KUMONREN_MODEL"], "stand-in")
        self.assertEqual(inputs["KUMONREN_TURN_LIMIT_MICRO"], "10000")
        before = {p.name: p.stat().st_mtime_ns for p in self.output.iterdir()}
        self.server.seen.clear()
        code, logs = self.cli("check", "--output", str(self.output))
        self.assertEqual(code, 0, logs)
        self.assertIn("Chat", logs)
        self.assertIn("sign-in", logs)
        self.assertEqual(self.server.seen, [])
        self.assertEqual({p.name: p.stat().st_mtime_ns for p in self.output.iterdir()}, before)

    def verify(self, browser_code):
        master, slave = pty.openpty()
        command = ["setsid", "--ctty", *self.erl, "setup", "verify", "--team", self.server.origin]
        try:
            try:
                cli = subprocess.Popen(command, cwd=self.cli_dir, env=self.env | {"TERM": "xterm"},
                                       stdin=slave, stdout=slave, stderr=slave)
            finally:
                os.close(slave)
            with cli:
                logs = b""
                entered = False
                try:
                    while select.select([master], [], [], 20)[0]:
                        try:
                            chunk = os.read(master, 4096)
                        except OSError as error:
                            if error.errno != errno.EIO:
                                raise
                            break  # Linux closes the PTY when the client exits.
                        if not chunk:
                            break
                        logs += chunk
                        if not entered and b"(hidden): " in logs:
                            os.write(master, browser_code.encode() + b"\r")
                            entered = True
                    else:
                        self.fail("CLI verification timed out " +
                                  ("after pasting the code" if entered else "before the prompt"))
                    status = cli.wait(timeout=5)
                finally:
                    if cli.poll() is None:
                        cli.kill()
        finally:
            os.close(master)
        self.assertTrue(browser_code.encode() not in logs, "terminal echoed the verification code")
        return status, logs.decode()

    def test_only_verified_admin_proof_replaces_saved_sign_in(self):
        location = self.root / "verification-client.json"
        self.env["KUMONREN_CONFIG"] = str(location)
        self.server.non_admin = True
        code, logs = self.verify("browser-code.signed-proof")
        self.assertNotEqual(code, 0, logs)
        self.assertIn("administrator", logs)
        self.assertFalse(location.exists())
        self.server.non_admin = False
        code, logs = self.verify("browser-code.signed-proof")
        self.assertEqual(code, 0, logs)
        self.assertIn("/login/terminal?setup_verify=", logs)
        self.assertIn("Verified: OpenID Connect sign-in", logs)
        self.assertEqual(stat.S_IMODE(location.stat().st_mode), 0o600)
        self.assertEqual(json.loads(location.read_text())["cookie"], "browser-code")
        saved = location.read_bytes()
        code, logs = self.verify("invalid-browser-code.invalid-proof")
        self.assertNotEqual(code, 0, logs)
        self.assertEqual(location.read_bytes(), saved)
        code, logs = self.verify("browser-code")
        self.assertNotEqual(code, 0, logs)
        self.assertEqual(location.read_bytes(), saved)
        mtime = location.stat().st_mtime_ns
        code, logs = self.cli("check")
        self.assertEqual(code, 0, logs)
        self.assertIn("sign-in", logs)
        self.assertNotIn("Verified:", logs)
        self.assertEqual(location.stat().st_mtime_ns, mtime)

    def test_verify_rejects_personal_token_sign_in(self):
        self.server.ways = {"kind": "token"}
        code, logs = self.cli("verify", "--team", self.server.origin)
        self.assertNotEqual(code, 0, logs)
        self.assertIn("company sign-in", logs)
        self.assertEqual([path for _, path, _ in self.server.seen], ["/api/v1/sign-in"])
        self.assertFalse(Path(self.env["KUMONREN_CONFIG"]).exists())

    def test_live_commands_verify_the_hub_certificate_and_name(self):
        path = self.root / "trusted authority.pem"
        path.write_bytes(self.certificate.read_bytes())
        self.env["KUMONREN_CA_FILE"] = str(path)
        config = self.root / "tls-client.json"
        self.env["KUMONREN_CONFIG"] = str(config)
        config.write_text(json.dumps({"url": self.server.origin, "cookie": "browser-code", "form_key": "form"}))
        code, logs = self.cli("check")
        self.assertEqual(code, 0, logs)
        other_name = self.server.origin.replace("localhost", "127.0.0.1")
        self.server.seen.clear()
        code, logs = self.cli("verify", "--team", other_name)
        self.assertNotEqual(code, 0, logs)
        self.assertEqual(self.server.seen, [])
        del self.env["KUMONREN_CA_FILE"]
        code, logs = self.cli("check")
        self.assertNotEqual(code, 0, logs)
        self.assertEqual(self.server.seen, [])

    def test_compose_round_trips_credentials_and_probes_the_chosen_public_address(self):
        self.env["KUMONREN_PUBLIC_URL"] = self.server.origin
        self.env["KUMONREN_SETUP_PUBLIC_PROBE"] = "yes"
        code, logs = self.setup("compose")
        self.assertEqual(code, 0, logs)
        self.assertEqual(self.server.seen[0], ("GET", "/healthz", None))
        inputs = self.output / "compose.env"
        self.assertEqual(stat.S_IMODE(inputs.stat().st_mode), 0o600)
        compose = ROOT / "deploy/compose"
        rendered = subprocess.run(
            ["docker", "compose", "--project-name", "team-setup-cli-config", "--env-file", str(inputs),
             "-f", str(compose / "compose.yaml"), "-f", str(compose / "team.yaml"),
             "config", "--format", "json"],
            capture_output=True, text=True, timeout=10,
            env={k: v for k, v in self.env.items() if not k.startswith("KUMONREN_")},
        )
        self.assertEqual(rendered.returncode, 0, "Compose could not parse its generated inputs")
        services = json.loads(rendered.stdout)["services"]
        environment = services["hub"]["environment"]
        # `compose config` escapes dollar signs for reuse as interpolatable YAML.
        self.assertTrue(environment["KUMONREN_OIDC_CLIENT_SECRET"].replace("$$", "$")
                        == self.oidc_secret, "OIDC credential changed")
        self.assertTrue(environment["KUMONREN_MODEL_KEY"].replace("$$", "$") == self.key,
                        "model credential changed")
        self.assertEqual(environment["KUMONREN_TEAM_SETUP"], "chat")
        self.assertNotIn("KUMONREN_MODEL_SETUP", environment)
        self.assertEqual(services["postgres"]["image"],
                         "registry.example.test/mirror/docker.io/library/"
                         "postgres:18-alpine@sha256:8b91ad9fee480dd9c050dd82285299bd6922db2a7cf19afb00fdb936ec561ce5")
        self.assertTrue(any(volume["source"] == str(self.output / "ca.pem")
                            for volume in services["team-config"]["volumes"]))

    def test_model_redirect_is_refused_without_following(self):
        self.server.redirect = True
        code, logs = self.setup("compose")
        self.assertNotEqual(code, 0)
        self.assertIn("Model", logs)
        self.assertEqual([row[1] for row in self.server.seen], ["/.well-known/openid-configuration",
                                                               "/v1/models", "/v1/chat/completions"])
        self.assertFalse(self.output.exists())

    def test_discovery_must_match_the_chosen_issuer_before_model_requests(self):
        self.server.discovery_issuer = "https://somebody-else.example.test"
        code, logs = self.setup("helm")
        self.assertNotEqual(code, 0)
        self.assertIn("issuer returned by discovery", logs)
        self.assertEqual(self.server.seen, [("GET", "/.well-known/openid-configuration", None)])
        self.assertFalse(self.output.exists())

    def test_private_ca_is_verified_not_bypassed(self):
        del self.env["KUMONREN_CA_FILE"]
        code, logs = self.setup("helm")
        self.assertNotEqual(code, 0)
        self.assertIn("Sign-in discovery (DNS/TLS)", logs)
        self.assertEqual(self.server.seen, [])
        self.assertFalse(self.output.exists())

    def test_required_model_and_budget_refuse_invalid_inputs_before_network(self):
        for change, field in (
            ({"KUMONREN_MODEL_URL": ""}, "KUMONREN_MODEL_URL"),
            ({"KUMONREN_MODEL_URL": self.server.origin.replace("https:", "http:")},
             "HTTPS required with a model secret"),
            ({"KUMONREN_TURN_LIMIT_MICRO": "1"}, "cannot pay for one request"),
        ):
            with self.subTest(field=field):
                original = self.env
                self.env = original | change
                try:
                    code, logs = self.setup("helm")
                finally:
                    self.env = original
                self.assertNotEqual(code, 0)
                self.assertIn(field, logs)
                self.assertEqual(self.server.seen, [])
                self.assertFalse(self.output.exists())

    def test_a_limit_per_turn_is_optional(self):
        del self.env["KUMONREN_TURN_LIMIT_MICRO"]
        code, logs = self.setup("helm")
        self.assertEqual(code, 0, logs)
        inputs = json.loads((self.output / "secret.json").read_text())["stringData"]
        self.assertEqual(inputs["KUMONREN_BUDGET_MICRO"], "1000000")
        self.assertNotIn("KUMONREN_TURN_LIMIT_MICRO", inputs)

    def test_existing_symlink_is_refused_without_overwriting(self):
        existing = self.root / "existing"
        existing.mkdir()
        secret = existing / "compose.env"
        secret.write_text("keep")
        self.output.symlink_to(existing, target_is_directory=True)
        code, logs = self.setup("compose")
        self.assertNotEqual(code, 0)
        self.assertIn("output directory", logs)
        self.assertEqual(secret.read_text(), "keep")


if __name__ == "__main__":
    unittest.main()
