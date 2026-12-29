#!/usr/bin/env python3
"""The job queue when a real node dies: SIGKILL, not an exit inside one VM.

Needs DATABASE_URL of a disposable PostgreSQL with every migration, gleam and
psql. The nodes are packages/jobs/test/queue_node.gleam. The event of the first
check stays in the database: audit.event refuses to delete.
"""

import os
import signal
import subprocess
import tempfile
import time
import uuid
from pathlib import Path

PACKAGE = Path(__file__).resolve().parents[3] / "packages/jobs"
RUN = "queue-nodes-" + uuid.uuid4().hex[:8]
# Oban gives the lead to another node only when the lease of the dead one, up to
# 30 s, is over, and a node asks for the lead every 30 s. Then comes our lease.
TAKEOVER_SECONDS = 90


def check(holds, message):
    if not holds:
        raise AssertionError(message)


def same(found, wanted, what):
    check(found == wanted, f"{what}: found {found}, expected {wanted}")


def sql(statement):
    command = ["psql", os.environ["DATABASE_URL"], "-XqAt", "-v", "ON_ERROR_STOP=1", "-c", statement]
    done = subprocess.run(command, capture_output=True, text=True)
    check(done.returncode == 0, f"{statement}: {done.stderr}")
    return done.stdout.split()


def until(holds, seconds, what):
    deadline = time.monotonic() + seconds
    while not holds():
        check(time.monotonic() < deadline, f"waited {seconds} s for: {what}")
        time.sleep(0.1)


class Node:
    """An operating system process in a group of its own."""

    alive = []

    def __init__(self, role, queue, name="node", **settings):
        self.name = name
        self.log = tempfile.TemporaryFile("w+")
        # Oban takes the name of its node from DYNO. Two nodes of one host would
        # otherwise share the host name and so the lead.
        names = {"NODE_ROLE": role, "NODE_QUEUE": queue, "DYNO": name}
        self.process = subprocess.Popen(
            ["gleam", "run", "--no-print-progress", "-m", "queue_node"],
            cwd=PACKAGE, env=os.environ | names | settings, start_new_session=True,
            stdin=subprocess.DEVNULL, stdout=self.log, stderr=subprocess.STDOUT,
        )
        Node.alive.append(self)

    def output(self):
        self.log.seek(0)
        return self.log.read()

    def wait_for(self, word):
        def told():
            running = self.process.poll() is None
            if word in self.output().split():
                return True
            check(running, f"{self.name} ended before it said {word}:\n{self.output()}")
            return False

        until(told, 60, f"{self.name} says {word}")

    def programs(self):
        """What runs in the group; a zombie does not run."""
        rows = subprocess.run(["ps", "-eo", "pgid=,stat=,comm="], capture_output=True, text=True, check=True)
        found = [line.split(None, 2) for line in rows.stdout.splitlines()]
        return [name for group, state, name in found if int(group) == self.process.pid and state[0] != "Z"]

    def kill(self):
        try:
            os.killpg(self.process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass  # the node ended by itself
        self.process.wait()
        until(lambda: not self.programs(), 5, f"{self.name} is dead")
        Node.alive.remove(self)

    def crash(self):
        check("beam.smp" in self.programs(), f"no BEAM to kill in {self.programs()}")
        self.kill()


def finish(role, queue, **settings):
    node = Node(role, queue, **settings)
    node.wait_for("stored")
    node.kill()


def clean():
    for node in list(Node.alive):
        node.kill()
    sql(f"delete from jobs.oban_jobs where queue like '{RUN}%'")
    # A killed leader leaves its row. Until it ends nobody leads, and a node may
    # not hear of new jobs, so the next scenario would see one node work alone.
    sql("delete from jobs.oban_peers where name = ':kumonren_jobs'")


def rows(queue):
    return sql(f"""
        select 'money' from public.queue_nodes_money where turn_id = '{queue}'
        union all select 'event' from audit.event where turn_id = '{queue}'
        union all select 'job' from jobs.oban_jobs where queue = '{queue}'""")


def death_inside_a_transaction():
    queue = f"{RUN}-transaction"
    node = Node("hold", queue)
    node.wait_for("inside")
    node.crash()
    # An open transaction would look the same, so the same request comes again.
    same(rows(queue), [], "rows of a dead node")
    check("stored" not in node.output().split(), "the node ended its transaction before it died")
    finish("request", queue)
    same(rows(queue), ["money", "event", "job"], "rows of the same request again")


def death_inside_a_job():
    queue = f"{RUN}-job"
    runs = lambda: sql(f"select node || ':' || attempt from public.queue_nodes_run where queue = '{queue}' order by attempt")
    finish("fill", queue, NODE_JOBS="1")
    first = Node("work", queue, "first", NODE_WORK_MS="8000")
    until(lambda: runs() == ["first:1"], 60, "the first node takes the job")
    first.crash()
    state = lambda: sql(f"select state || ':' || attempt from jobs.oban_jobs where queue = '{queue}'")
    same(state(), ["executing:1"], "the job of the dead node")
    Node("work", queue, "second", NODE_WORK_MS="0").wait_for("working")
    until(lambda: state() == ["completed:2"], TAKEOVER_SECONDS, "the second node finishes the job")
    same(runs(), ["first:1", "second:2"], "runs of the job")


def two_nodes_share_the_jobs():
    queue = f"{RUN}-shared"
    nodes = [Node("work", queue, name, NODE_WORK_MS="200") for name in ("left", "right")]
    for node in nodes:
        node.wait_for("working")
    finish("fill", queue, NODE_JOBS="30")
    done = lambda: sql(f"select count(*) from jobs.oban_jobs where queue = '{queue}' and state = 'completed' and attempt = 1")
    until(lambda: done() == ["30"], TAKEOVER_SECONDS, "30 jobs are done")
    found = sql(f"select job from public.queue_nodes_run where queue = '{queue}'")
    same(sorted(found, key=int), [str(number) for number in range(30)], "runs of the jobs")
    found = sql(f"select distinct node from public.queue_nodes_run where queue = '{queue}' order by node")
    same(found, ["left", "right"], "nodes that took part")


def main():
    # All nodes run the same build; two of them must not build at once.
    subprocess.run(["gleam", "build"], cwd=PACKAGE, check=True)
    sql("create table public.queue_nodes_money (turn_id text primary key)")
    try:
        sql("create table public.queue_nodes_run (queue text, job text, attempt integer, node text)")
        for scenario in (death_inside_a_transaction, death_inside_a_job, two_nodes_share_the_jobs):
            started = time.monotonic()
            try:
                scenario()
            except AssertionError:
                for node in Node.alive:
                    print(f"== {node.name}\n{node.output()}")
                raise
            finally:
                clean()
            print(f"{scenario.__name__}: ok, {time.monotonic() - started:.0f} s", flush=True)
    finally:
        sql("drop table if exists public.queue_nodes_money, public.queue_nodes_run")


if __name__ == "__main__":
    main()
