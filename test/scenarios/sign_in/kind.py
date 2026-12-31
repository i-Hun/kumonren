#!/usr/bin/env python3
"""The chart where the installer may not create Jobs and the provider has a
certificate of a private authority.

Run it after deploy/kind/up.sh, whose cluster and images it takes:
    python3 test/scenarios/sign_in/kind.py
It needs kubectl, Helm, jq and openssl, and makes and deletes the namespace `test`.
"""

import http.client
import json
import ssl
import string
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

from run import PASSWORDS, realm
from stack import (HUB, HUB_PORT, KEYCLOAK, KEYCLOAK_PORT, MODEL, SECRETS, Browser, Stack, check,
                   same)

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
CHART = str(ROOT / "deploy/helm/kumonren")
MIGRATIONS = sorted(path.name for path in (ROOT / "migrations").glob("*.sql"))
CONTEXT = "kind-kumonren"
# With the Service `keycloak` it makes the name keycloak.test for a pod.
NAMESPACE = "test"
INSTALLER = f"system:serviceaccount:{NAMESPACE}:installer"
AUTHORITIES = "/etc/ssl/certs/ca-certificates.crt"
PSQL = ("exec", "-i", "deployment/postgres", "--", "psql", "--username=kumonren",
        "--dbname=kumonren", "--no-psqlrc", "--quiet", "--tuples-only", "--no-align",
        "--set=ON_ERROR_STOP=1")
# The lock of scripts/migrate.sh.
MIGRATION_KEY = "hashtextextended('kumonren.migrations', 0)"


class Cluster(Stack):
    """The same hub and Keycloak, in the cluster of deploy/kind/up.sh."""

    def __enter__(self):
        self.directory = tempfile.TemporaryDirectory()
        self.files = Path(self.directory.name)
        self.started = []
        try:
            self.certificates()
            self.tls = ssl.create_default_context(cafile=self.files / "ca.crt")
            values = json.loads(self.run([
                "helm", "get", "values", "kumonren", "--kube-context", CONTEXT,
                "-n", "kumonren", "-o", "json"]))
            self.images = [f"--set=images.{name}={values['images'][name]}"
                           for name in ("hub", "engine", "migrate")]
            self.remove()
            self.install_neighbours()
        except BaseException:
            self.__exit__(*sys.exc_info())
            raise
        return self

    def __exit__(self, kind, error, trace):
        try:
            for process in self.started:
                self.stop(process)
            if kind:
                self.explain()
            self.remove()
        finally:
            self.directory.cleanup()

    def remove(self):
        self.kubectl("delete", "namespace", NAMESPACE, "--ignore-not-found", "--wait",
                     "--timeout=180s")

    def install_neighbours(self):
        """The database, Keycloak, the rights of the installer and the Secrets."""
        manifests = string.Template((HERE / "kind.yaml").read_text())
        self.kubectl("create", "-f", "-",
                     text=manifests.substitute(KEYCLOAK_PORT=KEYCLOAK_PORT))
        given = self.settings
        password = given["POSTGRES_PASSWORD"]
        file = lambda name: (self.files / name).read_text()
        secret = lambda name, data: {"apiVersion": "v1", "kind": "Secret",
                                     "metadata": {"name": name}, "stringData": data}
        # On stdin: everybody on this computer can read the arguments of a process.
        self.kubectl("create", "-f", "-", text=json.dumps({
            "apiVersion": "v1", "kind": "List", "items": [
                secret("postgres", {"POSTGRES_PASSWORD": password}),
                secret("kumonren", {
                    name: given[name] for name in (*SECRETS, *MODEL)
                    # The hub refuses a Mattermost token without an address.
                    if name not in ("POSTGRES_PASSWORD", "SCENARIO_ADMIN_PASSWORD",
                                    "KUMONREN_MATTERMOST_TOKEN")
                } | {
                    "DATABASE_URL": f"postgres://kumonren:{password}@postgres:5432/kumonren",
                    # Nobody sends a file here, and the hub starts without an answer.
                    "KUMONREN_S3_URL": "http://bucket.invalid", "KUMONREN_S3_REGION": "unused",
                    "KUMONREN_S3_BUCKET": "unused", "KUMONREN_S3_ACCESS_KEY": "unused",
                    "KUMONREN_S3_SECRET_KEY": given["KUMONREN_GARAGE_KEY"]}),
                secret("keycloak", {
                    "server.crt": file("server.crt"), "server.key": file("server.key"),
                    "realm.json": json.dumps(self.realm(given["KUMONREN_OIDC_CLIENT_SECRET"])),
                    "password": given["SCENARIO_ADMIN_PASSWORD"]}),
                {"apiVersion": "v1", "kind": "ConfigMap", "metadata": {"name": "authorities"},
                 "data": {"ca.crt": file("ca.crt")}},
                {"apiVersion": "v1", "kind": "ConfigMap", "metadata": {"name": "broken"},
                 "data": {"ca.crt": file("ca.crt").replace("-----END CERTIFICATE-----\n", "")}},
            ]}))
        self.kubectl("create", "-f", str(ROOT / "deploy/kind/postgres.yaml"))
        for name in ("postgres", "keycloak"):
            self.kubectl("rollout", "status", f"deployment/{name}", "--timeout=300s")

    def explain(self):
        """What a person needs to understand a failure. It must not hide that one."""
        def show(*arguments):
            print(f"== kubectl {' '.join(arguments)}", file=sys.stderr)
            try:
                print(self.hidden(self.kubectl(*arguments)), file=sys.stderr)
            except RuntimeError as error:
                print(error, file=sys.stderr)

        show("get", "pods", "-o", "wide")
        show("get", "events", "--sort-by=.lastTimestamp")
        try:
            pods = self.hubs()
        except RuntimeError:
            return
        for pod in pods:
            spec = pod["spec"]
            for container in spec.get("initContainers", []) + spec["containers"]:
                show("logs", "--tail=80", pod["metadata"]["name"], "-c", container["name"])

    def start(self, command, **options):
        process = subprocess.Popen(command, text=True, **options)
        self.started.append(process)
        return process

    def stop(self, process):
        if process.poll() is None:
            process.kill()
        process.wait()

    def run(self, command, text=None):
        done = subprocess.run(command, input=text, text=True, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE)
        if done.returncode:
            raise RuntimeError(f"{command[0]} failed:\n{self.hidden(done.stderr)}")
        return done.stdout

    def kubectl(self, *arguments, text=None):
        return self.run(self.kubectl_command(*arguments), text)

    def kubectl_command(self, *arguments):
        return ["kubectl", "--context", CONTEXT, "-n", NAMESPACE, *arguments]

    def helm_command(self, *arguments):
        return ["helm", *arguments, "--kube-as-user", INSTALLER, "--kube-context", CONTEXT,
                "-n", NAMESPACE]

    def sql(self, statement):
        return self.kubectl(*PSQL, text=statement + ";\n").split()

    def hubs(self):
        return json.loads(self.kubectl(
            "get", "pods", "-l", "app.kubernetes.io/component=hub", "-o", "json"))["items"]

    def endpoints(self):
        service = json.loads(self.kubectl("get", "endpoints", "kumonren-hub", "-o", "json"))
        return [address["targetRef"]["uid"] for subset in service.get("subsets", [])
                for address in subset.get("addresses", [])]

    def elected(self, count, candidates=None):
        """Only the leader listens. During turnover replacements wait in migrate."""
        def converged():
            nonlocal running, leader
            pods = self.hubs()
            if len(pods) != count or any(p["metadata"].get("deletionTimestamp") for p in pods):
                return False
            running = [p for p in pods if "running" in
                       state(p, "containerStatuses", "hub").get("state", {})]
            if candidates is None:
                if len(running) != count:
                    return False
            elif identities(running) != candidates:
                return False
            for pod in running:
                migrate = state(pod, "initContainerStatuses", "migrate")
                same(migrate["restartCount"], 0, "restarts of a migrate container")
                same(migrate["state"]["terminated"]["exitCode"], 0, "migration exit")
                same(state(pod, "containerStatuses", "hub")["restartCount"], 0, "hub restarts")
            ready = [p for p in running if state(p, "containerStatuses", "hub")["ready"]]
            check(len(ready) <= 1, "more than one hub serves")
            if not ready:
                return False
            leader = ready[0]
            return self.endpoints() == [leader["metadata"]["uid"]]

        running = leader = None
        self.until(converged, "one ready hub behind the Service and running standbys", seconds=300)
        return running, leader

    def logs(self, pod, container):
        return self.kubectl("logs", pod["metadata"]["name"], "-c", container)

    def authorities(self, pod):
        """How many authorities the hub in this pod trusts."""
        return int(self.kubectl("exec", pod["metadata"]["name"], "-c", "hub", "--",
                                "grep", "-c", "BEGIN CERTIFICATE", AUTHORITIES))

    def tunnel(self, target, local, port, address):
        """Reopen a broken tunnel to the same target."""
        opened = lambda: self.start(
            self.kubectl_command("port-forward", target, f"{local}:{port}"),
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        process = opened()

        def answers():
            nonlocal process
            if process.poll() is not None:
                process = opened()
            try:
                return Browser(self).open(address).status == 200
            except ConnectionRefusedError:  # It does not listen yet.
                return False
            except (OSError, http.client.HTTPException):
                self.stop(process)
                return False

        self.until(answers, f"answer of {target}")
        return process


def state(pod, kind, name):
    """The status of one container, empty before Kubernetes has written it."""
    found = [one for one in pod["status"].get(kind, []) if one["name"] == name]
    return found[0] if found else {}


def the_installer_may_create_no_jobs(cluster):
    # The status of this command is an error when the answer is no.
    answer = subprocess.run(
        cluster.kubectl_command("auth", "can-i", "create", "jobs", "--as", INSTALLER),
        text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    same(answer.stdout.strip(), "no", "may the installer create Jobs")
    refused = subprocess.run(
        cluster.helm_command("install", "refused", CHART, *cluster.images, "--timeout", "1m"),
        text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    check(refused.returncode != 0, "the default mode needs no Job")
    check("jobs" in refused.stderr and "forbidden" in refused.stderr,
          f"another refusal than that of Jobs:\n{cluster.hidden(refused.stderr)}")
    cluster.run(cluster.helm_command("uninstall", "refused"))
    print("ok: the installer may not create Jobs, and the default mode needs one")


def identities(pods):
    return {pod["metadata"]["uid"] for pod in pods}


def migration_locks(cluster, granted):
    # pg_locks splits a bigint key into two unsigned halves. Election uses two ints.
    return cluster.sql(f"""
        select count(*) from pg_locks
        where locktype = 'advisory' and granted = {granted} and objsubid = 1
          and database = (select oid from pg_database where datname = current_database())
          and classid::bigint = (({MIGRATION_KEY} >> 32) & 4294967295)
          and objid::bigint = ({MIGRATION_KEY} & 4294967295)""")


@contextmanager
def hold_migrations(cluster):
    holder = cluster.start(cluster.kubectl_command(*PSQL), stdin=subprocess.PIPE,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    holder.stdin.write(f"begin;\nselect pg_advisory_xact_lock({MIGRATION_KEY});\n")
    holder.stdin.flush()
    try:
        cluster.until(lambda: migration_locks(cluster, True) == ["1"], "lock of this check")
        yield
    finally:
        # The end of the session ends its transaction and gives the lock back.
        holder.stdin.close()
        same(holder.wait(timeout=60), 0, "migration lock holder")


def one_of_several_hubs_migrates(cluster):
    with hold_migrations(cluster):
        # The installer's Role has no right to PodDisruptionBudgets, so the budgets stay off,
        # as in deploy/helm/restricted.yaml. Later upgrades reuse the value.
        cluster.run(cluster.helm_command(
            "upgrade", "--install", "kumonren", CHART, *cluster.images,
            "--set=migrate.mode=initContainer", "--set=hub.replicas=3",
            "--set=disruptionBudgets=false",
            f"--set=hub.signIn.issuer={KEYCLOAK}/realms/acme",
            "--set=hub.signIn.clientId=kumonren", f"--set=hub.signIn.publicUrl={HUB}"))
        cluster.until(lambda: migration_locks(cluster, False) == ["3"],
                      "three migrations that wait for the lock")
        waiting = cluster.hubs()
        same(len(waiting), 3, "hubs")
        for pod in waiting:
            check("running" not in state(pod, "containerStatuses", "hub").get("state", {}),
                  "a hub runs before the migrations")

    pods, _ = cluster.elected(3)
    same(identities(pods), identities(waiting), "pods that ran the migrations")
    cluster.kubectl("rollout", "status", "deployment/kumonren-engine", "--timeout=300s")
    printed = [line for pod in pods for line in cluster.logs(pod, "migrate").splitlines()]
    same(sorted(printed), sorted(f"applied {name}" for name in MIGRATIONS),
         "the lines of all migrate containers")
    same(sorted(cluster.sql("select name from public.schema_migration")), MIGRATIONS,
         "the recorded migrations")
    print("ok: three hubs start together without a Job, and each migration is applied once")
    return pods


def each_leader(cluster, pods):
    """Test each original pod. New pods cannot win while their migrations are blocked."""
    # Service forwarding can pick a standby. Exercise the actual Service
    # from the engine, then forward the browser to its sole ready endpoint.
    probe = cluster.kubectl_command(
        "exec", "deployment/kumonren-engine", "--", "wget", "-q", "-T", "5",
        "-O", "/dev/null", "http://kumonren-hub:4000/healthz")
    originals = identities(pods)
    remaining = originals.copy()
    with hold_migrations(cluster):
        while remaining:
            _, leader = cluster.elected(len(pods), remaining)
            name = leader["metadata"]["name"]
            cluster.until(lambda: subprocess.run(probe).returncode == 0,
                          "the hub Service from the engine")
            tunnel = cluster.tunnel(f"pod/{name}", HUB_PORT, 4000, f"{HUB}/healthz")
            try:
                yield leader
            finally:
                cluster.stop(tunnel)
            remaining.remove(leader["metadata"]["uid"])
            if remaining:
                cluster.kubectl("delete", "pod", name, "--timeout=120s")
    restored, _ = cluster.elected(len(pods))
    for pod in restored:
        if pod["metadata"]["uid"] not in originals:
            same(cluster.logs(pod, "migrate"), "", "migrations on replacement")


def an_unknown_authority_is_refused(cluster, pods):
    """The control: without the authority the same hub gets nothing from Keycloak."""
    counts = set()
    for leader in each_leader(cluster, pods):
        # Only the reason in the log tells this from a hub that has not asked yet.
        cluster.until(lambda: "UnknownCa" in cluster.logs(leader, "hub"),
                      "refused certificate in the log of the leader")
        Browser(cluster).open(f"{HUB}/login/company").sign_in_failure(
            "no_answer", "a hub without the authority of Keycloak")
        counts.add(cluster.authorities(leader))
    [before] = counts
    print("ok: without its authority no hub trusts Keycloak")
    return before


def a_broken_authority_blocks_replacement_hubs(cluster):
    cluster.run(cluster.helm_command(
        "upgrade", "kumonren", CHART, "--reuse-values", "--set=hub.extraCertificates=broken"))
    reason = "hub.extraCertificates: Erlang cannot read ca.crt"

    def refused():
        for pod in cluster.hubs():
            try:
                if reason in cluster.logs(pod, "certificates"):
                    return True
            except RuntimeError:  # It has not started, or this is an old hub without it.
                pass
        return False

    cluster.until(refused, "refused certificate in the log of a new pod")
    check(not any(state(p, "containerStatuses", "hub").get("ready") for p in cluster.hubs()),
          "an old hub still serves after a replacement started")
    same(cluster.endpoints(), [], "ready Service endpoints with broken authority")
    print("ok: the old hubs stopped and the replacements refused the broken certificate")


def a_given_authority_is_trusted(cluster, before):
    cluster.run(cluster.helm_command(
        "upgrade", "kumonren", CHART, "--reuse-values", "--set=hub.extraCertificates=authorities",
        "--set=hub.replicas=2"))

    pods, _ = cluster.elected(2)
    for pod in pods:
        same([one["name"] for one in pod["spec"]["initContainers"]],
             ["certificates", "migrate"], "init containers of the new hub")
        same(cluster.logs(pod, "migrate"), "", "the second run of the migrations")
        same(cluster.authorities(pod), before + 1, "authorities of the hub")
    print("ok: the hub has one authority more, and the migrations had nothing to do")

    cluster.tunnel("service/keycloak", KEYCLOAK_PORT, KEYCLOAK_PORT, f"{KEYCLOAK}/realms/acme")
    for _ in each_leader(cluster, pods):
        ada = Browser(cluster)
        cluster.until(ada.ready, "settings of Keycloak in the hub")
        ada.sign_in("ada", PASSWORDS["ada"])
        same(ada.is_in(), True, "Ada in the browser")
        same(cluster.sql("select count(*) from people.person where issuer <> 'local'"), ["1"],
             "people")
    print("ok: with its authority a person signs in at Keycloak through either hub")


def a_backup_holds_the_migrations(cluster):
    """docs/BACKUP.md, where no Job shows the way to the database."""
    directory = cluster.files / "backups"
    cluster.run(["env", "KUMONREN_PLATFORM=kubernetes", f"KUMONREN_CONTEXT={CONTEXT}",
                 f"KUMONREN_NAMESPACE={NAMESPACE}", "KUMONREN_RELEASE=kumonren",
                 f"KUMONREN_BACKUP_DIR={directory}", "KUMONREN_BACKUP_KEEP=1",
                 str(ROOT / "deploy/backup/backup.sh"), "full"])
    [dump] = directory.glob("*/db.dump")
    with dump.open("rb") as file:
        table = subprocess.run(
            cluster.kubectl_command("exec", "-i", "deployment/postgres", "--", "pg_restore",
                                    "--data-only", "--table=schema_migration", "--file=-"),
            stdin=file, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    check(table.returncode == 0, f"pg_restore failed:\n{cluster.hidden(table.stderr)}")
    same([name for name in MIGRATIONS if name not in table.stdout], [],
         "migrations that the backup lacks")
    print("ok: a backup finds the database without a Job")


def main():
    with Cluster(realm) as cluster:
        the_installer_may_create_no_jobs(cluster)
        pods = one_of_several_hubs_migrates(cluster)
        before = an_unknown_authority_is_refused(cluster, pods)
        a_broken_authority_blocks_replacement_hubs(cluster)
        a_given_authority_is_trusted(cluster, before)
        a_backup_holds_the_migrations(cluster)


if __name__ == "__main__":
    main()
