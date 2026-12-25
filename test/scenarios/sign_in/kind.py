#!/usr/bin/env python3
"""The chart where the installer may not create Jobs and the provider has a
certificate of a private authority (#232).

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
from pathlib import Path

from run import PASSWORDS, realm
from stack import (HUB, HUB_PORT, KEYCLOAK, KEYCLOAK_PORT, MODEL, SECRETS, Browser, Stack, check,
                   same)

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
CHART = str(ROOT / "deploy/helm/kumoren")
MIGRATIONS = sorted(path.name for path in (ROOT / "migrations").glob("*.sql"))
CONTEXT = "kind-kumoren"
# With the Service `keycloak` it makes the name keycloak.test for a pod.
NAMESPACE = "test"
INSTALLER = f"system:serviceaccount:{NAMESPACE}:installer"
AUTHORITIES = "/etc/ssl/certs/ca-certificates.crt"
PSQL = ("exec", "-i", "deployment/postgres", "--", "psql", "--username=kumoren",
        "--dbname=kumoren", "--no-psqlrc", "--quiet", "--tuples-only", "--no-align",
        "--set=ON_ERROR_STOP=1")
# The lock of scripts/migrate.sh.
LOCK = "select pg_advisory_xact_lock(hashtextextended('kumoren.migrations', 0));"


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
                "helm", "get", "values", "kumoren", "--kube-context", CONTEXT,
                "-n", "kumoren", "-o", "json"]))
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
                secret("kumoren", {
                    name: given[name] for name in (*SECRETS, *MODEL)
                    # The hub refuses a Mattermost token without an address.
                    if name not in ("POSTGRES_PASSWORD", "SCENARIO_ADMIN_PASSWORD",
                                    "KUMOREN_MATTERMOST_TOKEN")
                } | {
                    "DATABASE_URL": f"postgres://kumoren:{password}@postgres:5432/kumoren",
                    # Nobody sends a file here, and the hub starts without an answer.
                    "KUMOREN_S3_URL": "http://bucket.invalid", "KUMOREN_S3_REGION": "unused",
                    "KUMOREN_S3_BUCKET": "unused", "KUMOREN_S3_ACCESS_KEY": "unused",
                    "KUMOREN_S3_SECRET_KEY": given["KUMOREN_GARAGE_KEY"]}),
                secret("keycloak", {
                    "server.crt": file("server.crt"), "server.key": file("server.key"),
                    "realm.json": json.dumps(self.realm(given["KUMOREN_OIDC_CLIENT_SECRET"])),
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

    def finish(self, process):
        """The end of a command that ran in the background."""
        _, stderr = process.communicate()
        check(process.returncode == 0, f"{process.args[0]} failed:\n{self.hidden(stderr)}")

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

    def ready_hubs(self):
        return [pod for pod in self.hubs()
                if state(pod, "containerStatuses", "hub").get("ready")]

    def logs(self, pod, container):
        return self.kubectl("logs", pod["metadata"]["name"], "-c", container)

    def authorities(self, pod):
        """How many authorities the hub in this pod trusts."""
        return int(self.kubectl("exec", pod["metadata"]["name"], "-c", "hub", "--",
                                "grep", "-c", "BEGIN CERTIFICATE", AUTHORITIES))

    def tunnel(self, service, local, port, address):
        """Leads `address` to a service, with a new tunnel when one breaks."""
        opened = lambda: self.start(
            self.kubectl_command("port-forward", f"service/{service}", f"{local}:{port}"),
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

        self.until(answers, f"answer of {service}")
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


def one_of_several_hubs_migrates(cluster):
    locks = lambda granted: cluster.sql(
        f"select count(*) from pg_locks where locktype = 'advisory' and granted = {granted}")
    holder = cluster.start(cluster.kubectl_command(*PSQL), stdin=subprocess.PIPE,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    holder.stdin.write(f"begin;\n{LOCK}\n")
    holder.stdin.flush()
    cluster.until(lambda: locks(True) == ["1"], "lock of this check")

    install = cluster.start(cluster.helm_command(
        "upgrade", "--install", "kumoren", CHART, *cluster.images, "--wait", "--timeout", "5m",
        "--set=migrate.mode=initContainer", "--set=hub.replicas=3",
        f"--set=hub.signIn.issuer={KEYCLOAK}/realms/acme", "--set=hub.signIn.clientId=kumoren",
        f"--set=hub.signIn.publicUrl={HUB}"), stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)

    def all_wait():
        if install.poll() is not None:
            cluster.finish(install)
            raise AssertionError("helm did not wait for the migrations")
        return locks(False) == ["3"]

    cluster.until(all_wait, "three migrations that wait for the lock")
    pods = cluster.hubs()
    same(len(pods), 3, "hubs")
    for pod in pods:
        check("running" not in state(pod, "containerStatuses", "hub").get("state", {}),
              "a hub runs before the migrations")
    # The end of the session ends its transaction and gives the lock back.
    holder.stdin.close()
    holder.wait(timeout=60)
    cluster.finish(install)

    pods = cluster.hubs()
    same(len(pods), 3, "hubs")
    printed = [line for pod in pods for line in cluster.logs(pod, "migrate").splitlines()]
    same(sorted(printed), sorted(f"applied {name}" for name in MIGRATIONS),
         "the lines of all migrate containers")
    same(sorted(cluster.sql("select name from public.schema_migration")), MIGRATIONS,
         "the recorded migrations")
    for pod in pods:
        same(state(pod, "initContainerStatuses", "migrate")["restartCount"], 0,
             "restarts of a migrate container")
    print("ok: three hubs start together without a Job, and each migration is applied once")


def an_unknown_authority_is_refused(cluster):
    """The control: without the authority the same hub gets nothing from Keycloak."""
    # Only the reason in the log tells this from a hub that has not asked yet.
    for pod in cluster.hubs():
        cluster.until(lambda: "UnknownCa" in cluster.logs(pod, "hub"),
                      "refused certificate in the log of a hub")
    tunnel = cluster.tunnel("kumoren-hub", HUB_PORT, 4000, f"{HUB}/healthz")
    status = Browser(cluster).open(f"{HUB}/login/company").status
    check(status != 303, "a hub trusts an authority that nobody gave it")
    cluster.stop(tunnel)
    print("ok: without its authority the hub does not trust Keycloak")


def a_broken_authority_stops_only_the_new_hub(cluster):
    cluster.run(cluster.helm_command(
        "upgrade", "kumoren", CHART, "--reuse-values", "--set=hub.extraCertificates=broken"))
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
    check(cluster.ready_hubs(), "no old hub serves after a broken certificate")
    print("ok: a broken certificate stops the new hub with a reason, and the old ones serve")


def a_given_authority_is_trusted(cluster):
    # The pod with the broken certificate is still there and has no running hub.
    before = cluster.authorities(cluster.ready_hubs()[0])
    cluster.run(cluster.helm_command(
        "upgrade", "kumoren", CHART, "--reuse-values", "--set=hub.extraCertificates=authorities",
        "--set=hub.replicas=2", "--wait", "--timeout", "5m"))

    def only_new():
        return [[one["name"] for one in pod["spec"]["initContainers"]]
                for pod in cluster.hubs()] == [["certificates", "migrate"]] * 2

    cluster.until(only_new, "end of the old hubs")
    for pod in cluster.hubs():
        same(cluster.logs(pod, "migrate"), "", "the second run of the migrations")
        same(cluster.authorities(pod), before + 1, "authorities of the hub")
    print("ok: the hub has one authority more, and the migrations had nothing to do")

    cluster.tunnel("kumoren-hub", HUB_PORT, 4000, f"{HUB}/healthz")
    cluster.tunnel("keycloak", KEYCLOAK_PORT, KEYCLOAK_PORT, f"{KEYCLOAK}/realms/acme")
    ada = Browser(cluster)
    cluster.until(lambda: ada.open(f"{HUB}/login/company").status == 303,
                  "settings of Keycloak in the hub")
    ada.sign_in("ada", PASSWORDS["ada"])
    same(ada.is_in(), True, "Ada in the browser")
    same(cluster.sql("select count(*) from people.person where issuer <> 'local'"), ["1"],
         "people")
    print("ok: with its authority a person signs in at Keycloak")


def a_backup_holds_the_migrations(cluster):
    """docs/BACKUP.md, where no Job shows the way to the database."""
    directory = cluster.files / "backups"
    cluster.run(["env", "KUMOREN_PLATFORM=kubernetes", f"KUMOREN_CONTEXT={CONTEXT}",
                 f"KUMOREN_NAMESPACE={NAMESPACE}", "KUMOREN_RELEASE=kumoren",
                 f"KUMOREN_BACKUP_DIR={directory}", "KUMOREN_BACKUP_KEEP=1",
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
        one_of_several_hubs_migrates(cluster)
        an_unknown_authority_is_refused(cluster)
        a_broken_authority_stops_only_the_new_hub(cluster)
        a_given_authority_is_trusted(cluster)
        a_backup_holds_the_migrations(cluster)


if __name__ == "__main__":
    main()
