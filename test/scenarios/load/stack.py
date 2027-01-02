"""The stack in Compose: secrets, certificates, the history of a company, and what the
containers and the database say about themselves."""

import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import time
from collections import defaultdict
from pathlib import Path

import machine
import peers
from company import BUDGET, INPUT_PRICE, ISSUER, MODEL, OUTPUT_PRICE, person_id
from script import SERVER
from seed import ADMINISTRATOR, seed_sql

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
PROJECT = "kumonren-load"
HUB_PORT = int(os.environ.get("LOAD_HUB_PORT", "4330"))
HUB = "https://hub.test"
# Where the synthetic services tell what they saw.
PEERS = {"provider": "http://127.0.0.1:8080", "launcher": "http://127.0.0.1:4100",
         "tools": "http://127.0.0.1:8080", "people": "https://127.0.0.1:8443"}
SECRETS = (
    "KUMONREN_GARAGE_KEY", "POSTGRES_PASSWORD", "KUMONREN_TOKEN", "LAUNCHER_TOKEN", "KUMONREN_GATE_TOKEN", "KUMONREN_ENGINE_TOKEN",
    "KUMONREN_TURN_KEY", "KUMONREN_MODEL_KEY", "KUMONREN_MCP_SECRET",
    "KUMONREN_MCP_SESSION_KEY", "KUMONREN_OIDC_CLIENT_SECRET", "KUMONREN_GRANT_SECRET",
)
SETTINGS = {
    "KUMONREN_MODEL": MODEL, "KUMONREN_MODEL_PROFILE": "guided", "KUMONREN_PRICE_VERSION": "load",
    "KUMONREN_INPUT_PRICE": str(INPUT_PRICE), "KUMONREN_OUTPUT_PRICE": str(OUTPUT_PRICE),
    "KUMONREN_MAX_OUTPUT_TOKENS": "4000", "KUMONREN_CONTEXT_TOKENS": "128000",
    "KUMONREN_MODEL_URL": "http://provider:8080/v1", "KUMONREN_MODEL_TIMEOUT_SECONDS": "60",
    "KUMONREN_CLAIM_SECONDS": "30", "KUMONREN_BUDGET_MICRO": str(BUDGET),
    "KUMONREN_TURN_LIMIT_MICRO": str(BUDGET), "KUMONREN_TURN_REQUEST_LIMIT": "20",
    "KUMONREN_OIDC_ISSUER": ISSUER, "KUMONREN_OIDC_CLIENT_ID": peers.People.CLIENT,
    "KUMONREN_PUBLIC_URL": HUB, "LOAD_HUB_PORT": str(HUB_PORT),
}


def check(holds, message):
    if not holds:
        raise AssertionError(message)


def same(found, wanted, what):
    check(found == wanted, f"{what}: found {found!r}, expected {wanted!r}")


def openssl(*arguments, given=None):
    return subprocess.run(["openssl", *arguments], input=given, check=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout


def certificates(files):
    """An authority for this run, a certificate for people.test and a key for its tokens."""
    at = lambda name: str(files / name)
    # The defaults of openssl differ from one computer to another, and Python is strict.
    (files / "ca.cnf").write_text(
        "[req]\ndistinguished_name = name\nx509_extensions = authority\n[name]\n[authority]\n"
        "basicConstraints = critical, CA:TRUE\nkeyUsage = critical, keyCertSign\n"
        "subjectKeyIdentifier = hash\n")
    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-config",
            at("ca.cnf"), "-subj", "/CN=load", "-keyout", at("ca.key"), "-out", at("ca.crt"))
    openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=people.test",
            "-keyout", at("server.key"), "-out", at("server.csr"))
    (files / "names").write_text("subjectAltName=DNS:people.test\n")
    openssl("x509", "-req", "-in", at("server.csr"), "-CA", at("ca.crt"), "-CAkey", at("ca.key"),
            "-days", "2", "-extfile", at("names"), "-out", at("server.crt"))
    openssl("genrsa", "-out", at("signing.key"), "2048")
    # The older form is a plain list of the numbers.
    openssl("rsa", "-in", at("signing.key"), "-traditional", "-out", at("numbers.pem"))
    printed = openssl("asn1parse", "-in", at("numbers.pem"))
    numbers = re.findall(rb"INTEGER\s*:([0-9A-F]+)", printed)
    # RFC 8017: version, n, e, d, p, q and the numbers of the Chinese remainder theorem.
    names = ("version", "n", "e", "d", "p", "q", "dp", "dq", "qinv")
    (files / "signing.json").write_text(json.dumps(
        {name: number.decode() for name, number in zip(names, numbers, strict=True)}))
    (files / "signing.json").chmod(0o600)
    # The hub runs as another user, even when the caller sets umask 077.
    for name in ("ca.crt", "server.crt"):
        (files / name).chmod(0o644)


def measured_code(source):
    """The commit of a checkout, and whether what is built from it differs from that."""
    git = lambda *arguments: subprocess.run(
        ["git", "-C", str(source), *arguments], text=True, stdout=subprocess.PIPE,
        stderr=subprocess.PIPE)
    # A plain directory inside of another checkout has no commit of its own.
    if not (source / ".git").exists() or (commit := git("rev-parse", "HEAD")).returncode:
        return "not a git checkout"
    changed = git("status", "--porcelain", "--", "apps", "packages", "migrations", "deploy")
    return commit.stdout.strip() + (", with changes not committed" if changed.stdout else "")


class Stack:
    def __init__(self, profile, keep=False, source=ROOT, replace=False):
        self.profile = profile
        self.keep = keep
        self.replace = replace
        source = Path(source).resolve()
        self.compose_file = source / "deploy/compose/compose.yaml"
        if not self.compose_file.is_file():
            raise SystemExit(f"no {self.compose_file}")
        self.measured = measured_code(source)
        self.settings = {name: secrets.token_hex(32) for name in SECRETS} | SETTINGS | {
            "KUMONREN_ENGINE_CONCURRENCY": str(profile.concurrency),
            "LOAD_HUB_CPUS": f"{profile.hub_cpus:g}"}
        self.settings["LOAD_SCENARIO"] = str(HERE)
        self.computer = machine.Machine()

    def __enter__(self):
        # Before anything that `__exit__` would remove.
        if not self.replace and self.containers():
            raise SystemExit(f"containers of the project {PROJECT} run already, perhaps of "
                             "another run; --replace removes them")
        self.files = Path(tempfile.mkdtemp(prefix="kumonren-load-"))
        self.files.chmod(0o755)
        self.settings["LOAD_FILES"] = str(self.files)
        # Without its own file Compose would read deploy/compose/.env.
        (self.files / "empty.env").touch()
        try:
            certificates(self.files)
            self.remove()
            self.compose("build", "migrate", "hub", "engine")
            self.compose("up", "--detach", "--wait", "postgres")
            self.compose("run", "--rm", "migrate")
        except BaseException:
            self.__exit__(*sys.exc_info())
            raise
        return self

    def __exit__(self, kind, error, trace):
        try:
            if kind:
                for service in ("hub", "engine"):
                    print(self.last_lines(service), file=sys.stderr)
        except RuntimeError as failure:
            print(failure, file=sys.stderr)
        finally:
            if self.keep:
                print(f"kept: project {PROJECT}, files {self.files}", file=sys.stderr)
            else:
                self.remove()
                shutil.rmtree(self.files)

    def last_lines(self, service):
        """The newest 60 of all containers of a service together."""
        printed = self.compose("logs", "--no-color", "--timestamps", "--tail", "60", service)
        lines = sorted(printed.splitlines(), key=lambda line: line.partition("|")[2])
        return self.hidden("\n".join(lines[-60:]))

    def remove(self):
        self.compose("down", "--volumes", "--remove-orphans")

    def start(self):
        self.compose("up", "--detach", "--wait", "--scale", f"engine={self.profile.engines}",
                     "--scale", f"hub={self.profile.hubs}",
                     "hub", "balancer", "engine", "mcp-gateway", *PEERS)
        self.hubs = {hub: self.inspected(hub)["StartedAt"] for hub in self.containers("hub")}
        same(len(self.hubs), self.profile.hubs, "hubs")
        self.publish()
        self.sql("select pg_stat_statements_reset()")

    def publish(self):
        """The MCP server for everybody, until the gateway has read of it."""
        loads = lambda: self.compose("logs", "--no-log-prefix", "mcp-gateway").count(
            "loaded config from")
        deadline = time.monotonic() + 30

        def wait_for(count):
            while loads() < count:
                check(time.monotonic() < deadline, "the gateway does not read its configuration")
                time.sleep(0.5)

        wait_for(1)
        before = loads()
        self.compose("exec", "-T", "hub", "/app/entrypoint.sh", "run", "server", "publish",
                     person_id(ADMINISTRATOR), "company", SERVER, "/dev/stdin",
                     text=peers.Tools.published())
        wait_for(before + 1)

    def inspected(self, container):
        return json.loads(self.run(["docker", "inspect", container]))[0]["State"]

    def hub_end(self):
        """Why a hub that started with the run is no longer there, or None."""
        states = {hub: self.inspected(hub) for hub in self.hubs}
        gone = [state for hub, state in states.items()
                if not state["Running"] or state["StartedAt"] != self.hubs[hub]]
        if not gone:
            return None
        state = gone[0]
        return (f"it {'was restarted' if state['Running'] else 'stopped'}: "
                f"OOMKilled {state['OOMKilled']}, exit code {state['ExitCode']}")

    def run(self, command, text=None):
        done = subprocess.run(command, env=os.environ | self.settings, input=text, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if done.returncode:
            raise RuntimeError(f"{' '.join(command[-3:])[:200]} failed:\n"
                               f"{self.hidden(done.stderr[-4000:])}")
        return done.stdout

    def compose(self, *arguments, text=None):
        extra = os.environ.get("LOAD_COMPOSE_EXTRA")
        more = [Path(extra).resolve()] if extra else []
        files = [self.compose_file, HERE / "compose.yaml", *more]
        return self.run([
            "docker", "compose", "--project-name", PROJECT,
            "--env-file", str(self.files / "empty.env"),
            *(part for file in files for part in ("--file", str(file))), *arguments], text)

    def hidden(self, text):
        for name in SECRETS:
            text = text.replace(self.settings[name], f"<{name}>")
        return text

    def sql(self, statements):
        return self.compose(
            "exec", "-T", "postgres", "psql", "--username=kumonren", "--dbname=kumonren",
            "--no-psqlrc", "--quiet", "--tuples-only", "--no-align",
            "--set=ON_ERROR_STOP=1", text=statements + ";\n")

    def rows(self, query):
        """The rows of a query as dictionaries."""
        printed = self.sql(f"select row_to_json(found) from ({query}) found")
        return [json.loads(line) for line in printed.split("\n") if line]

    def seed(self):
        self.sql(seed_sql(self.profile, self.share_totals()))

    def share_totals(self):
        """Whether the migrations of the source have the totals of the shares."""
        return self.rows(
            "select to_regclass('usage.share_total') is not null as there")[0]["there"]

    def spread_confirmations(self):
        """As if people had come one after another, so that the provider is asked all the time."""
        self.sql("update people.browser_session set confirmed_at = "
                 "clock_timestamp() - random() * interval '15 minutes'")

    def recent_waits(self):
        """How long the turns of the last 30 seconds waited or still wait for an engine."""
        return [row["wait"] for row in self.rows("""
            select extract(epoch from coalesce(
              (select min(e.created_at) from audit.event e
               where e.turn_id = t.turn_id and e.kind = 'turn.claimed'),
              clock_timestamp()) - t.created_at) as wait
            from sessions.turn t
            where t.created_at > clock_timestamp() - interval '30 seconds'
              and (t.claim_key is not null or t.state = 'running')""")]

    def unfinished(self):
        return self.rows("""
            select (select count(*) from sessions.turn where state = 'running') as turns,
              (select count(*) from usage.reservation where state in ('reserved', 'sent'))
                as requests,
              (select count(*) from sessions.turn
               where sandbox_name = sessions.turn_sandbox(turn_id)
                 and sandbox_removed_at is null) as sandboxes""")[0]

    def waiting(self):
        """How many turns no engine has taken yet."""
        return self.rows("""
            select count(*) as turns from sessions.turn
            where state = 'running' and claim_key is null""")[0]["turns"]

    def containers(self, service=None):
        filters = ["--filter", f"label=com.docker.compose.project={PROJECT}"]
        if service:
            filters += ["--filter", f"label=com.docker.compose.service={service}"]
        # The whole ids: the cgroups are named after them.
        return self.run(["docker", "ps", "--quiet", "--no-trunc", *filters]).split()

    def kill_engine(self):
        """The moment of the kill by the clock of this computer, which the containers share."""
        victim = self.containers("engine")[0]
        self.run(["docker", "kill", "--signal", "KILL", victim])
        return float(self.sql("select extract(epoch from clock_timestamp())"))

    def flush_ms(self):
        """How long the disk under the database takes to flush, or None."""
        try:
            printed = self.compose("exec", "-T", "--user", "postgres", "postgres", "sh", "-c",
                                   'pg_test_fsync -s 1 -f "$PGDATA/load-fsync"')
        except RuntimeError as error:
            print(f"no flush of the disk: {error}", file=sys.stderr)
            return None
        if (found := machine.flush_ms(printed)) is None:
            print(f"no flush of the disk in: {printed[-500:]}", file=sys.stderr)
        return found

    def sample(self):
        """Processor in per cent of one, memory in bytes, what the database waits for and
        what the computer says of itself."""
        containers = self.containers()
        computer = self.computer.read(containers)
        printed = self.run(["docker", "stats", "--no-stream", "--format", "{{json .}}",
                            *containers])
        services = defaultdict(lambda: {"cpu": 0, "memory": 0, "containers": 0, "cpu_most": 0})
        for found in map(json.loads, printed.splitlines()):
            name = found["Name"].removeprefix(f"{PROJECT}-").rsplit("-", 1)[0]
            cpu = float(found["CPUPerc"].rstrip("%").replace("--", "0") or 0)
            service = services[name]
            service["cpu"] += cpu
            service["cpu_most"] = max(service["cpu_most"], cpu)
            service["memory"] += size(found["MemUsage"].split("/")[0])
            service["containers"] += 1
        activity = self.rows("""
            select extract(epoch from clock_timestamp()) as at, coalesce(state, 'background')
              as state, coalesce(wait_event_type || '/' || wait_event, 'none') as wait,
              count(*) as sessions
            from pg_stat_activity where datname = current_database()
              and pid <> pg_backend_pid() group by 2, 3""")
        return {"at": activity[0]["at"] if activity else None, "load": os.getloadavg()[0],
                "services": services, "activity": activity, "machine": computer}

    def peer_stats(self, service):
        # The certificate is for another name than this address.
        return json.loads(self.compose(
            "exec", "-T", service, "python3", "-c", "import ssl, urllib.request as r; "
            f"print(r.urlopen('{PEERS[service]}/stats', context=ssl._create_unverified_context())"
            ".read().decode())"))

    def statements(self):
        """Where the time of the database went."""
        return self.rows("""
            select round(total_exec_time)::bigint as total_ms,
              round(total_plan_time)::bigint as plan_ms, calls,
              round(mean_exec_time::numeric, 3) as mean_ms, rows,
              regexp_replace(query, '\\s+', ' ', 'g') as query
            from pg_stat_statements where dbid = (
              select oid from pg_database where datname = current_database())
            order by total_exec_time desc limit 15""")

    def statement_calls(self):
        """All statements since the seed."""
        return self.rows("""
            select coalesce(sum(calls), 0)::bigint as calls from pg_stat_statements
            where dbid = (select oid from pg_database where datname = current_database())
            """)[0]["calls"]


def size(text):
    """Bytes of `12.3MiB`."""
    number, unit = re.fullmatch(r"([\d.]+)\s*([kKMGT]?i?B)", text.strip()).groups()
    step = 1024 if "i" in unit else 1000
    return float(number) * step ** " KMGT".index(unit[0].upper() if len(unit) > 1 else " ")
