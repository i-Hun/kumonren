"""Recover one real turn across two failures, using only the disposable Compose project."""

import http.client
import json
import os
import secrets
import subprocess
import time

import provider
from stack import COMPOSE, HERE, PORTS, Stack, ask, check, same, until

SUMMARY = "Customer 7 was found."
FINAL = "Check the outcome before trying again."
SESSION = "/api/v1/sessions/recovery"

LEADER = """
select host(client_addr) from pg_locks join pg_stat_activity using (pid)
where locktype = 'advisory' and granted and classid = 170219 and objid = 74 and objsubid = 2
"""

# This writer stays connected across the cut. Its first insert must work,
# and hold the election behind it until rollback. Neither the gap before
# takeover nor a fresh autocommit after it may admit the old tag.
FENCE = r"""
select backend, 'kumonren:' || epoch as tag from jobs.leadership \gset
set application_name = :'tag';
set statement_timeout = '30s';
begin;
insert into jobs.oban_jobs (queue, worker) values ('drill', 'stale_writer');
select pg_terminate_backend(:backend, 5000);
do $$
begin
  while not exists (
    select from pg_locks where locktype = 'advisory' and granted
      and classid = 170219 and objid = 74 and objsubid = 2
      and pg_backend_pid() = any(pg_blocking_pids(pid))
  ) loop
    perform pg_sleep(0.05);
  end loop;
  begin
    perform jobs.fence(current_setting('application_name'));
    raise exception 'writer admitted without its direct session';
  exception when sqlstate 'K0001' then null;
  end;
end
$$;
rollback;
do $$
declare old_epoch bigint := split_part(current_setting('application_name'), ':', 2)::bigint;
begin
  while (select epoch from jobs.leadership) <= old_epoch loop
    perform pg_sleep(0.1);
  end loop;
end
$$;
\set ON_ERROR_STOP off
insert into jobs.oban_jobs (queue, worker) values ('drill', 'stale_writer');
\echo :SQLSTATE
"""


def check_events(turn_id, prefix, resumed, whole):
    same(prefix + resumed, whole, "journal resumed at the pre-failure cursor")
    same([number for number, _ in whole], list(range(1, len(whole) + 1)), "event ids")
    for number, event in whole:
        same((event["turn_id"], event["sequence"]), (turn_id, number), "event position")
    kinds = [event["kind"] for _, event in whole]
    same(kinds[0], "turn.opened", "opening")
    ends = [kind for kind in kinds if kind in ("turn.done", "turn.stopped", "turn.failed")]
    same(ends, ["turn.done"], "one successful final event")
    same(kinds[-1], "turn.done", "nothing after the final event")


def check_cost(attempts, cost):
    """The provider reports one input and one output token: one microdollar rounded up.
    Its context refusal and the send interrupted by promotion must hold the full maximum."""
    same([row["step"] for row in attempts], [
        "model-1", "model-2", "model-3", "summary", "model-3/compact-1", "model-4", "model-4/2",
    ], "one reservation for each send, including both interrupted steps")
    held = 0
    for row in attempts:
        if row["step"] in ("model-3", "model-4"):
            same((row["state"], row["cost"]), ("sent", None), row["step"])
            check(row["maximum"] > 1, "the hold must distinguish the maximum from the price")
            held += row["maximum"]
        else:
            same((row["state"], row["cost"]), ("settled", 1), row["step"])
    same(cost, {"settled_micro": 5, "held_micro": held}, "turn cost including both full holds")


def script():
    """Two reads leave a safe cut. A context refusal forces a paid checkpoint before
    the call that needs permission. The first final completion stays in flight."""
    def call(name, number, content=""):
        arguments = {"tool": f"new/{name}", "arguments": {"id": number}}
        return {"content": content, "tool_calls": [{
            "id": f"c{number}", "type": "function", "function": {
                "name": "call_tool", "arguments": json.dumps(arguments)}}]}

    replies = [call("find", 1, "Before the cut. " * 300), call("find", 2),
               None, {"content": SUMMARY}, call("slow", 3),
               {"content": "This reply must not survive."}, {"content": FINAL}]
    mappings = []
    for index, message in enumerate(replies):
        mapping = provider.reply(1, {}, message or {})
        mapping.update(scenarioName="recovery", requiredScenarioState=str(index) if index else "Started",
                       newScenarioState=str(index + 1))
        if message is None:
            mapping["response"] = {"status": 400, "headers": {"content-type": "application/json"},
                                   "jsonBody": {"error": {"code": "context_length_exceeded"}}}
        if index == 5:
            mapping["response"]["fixedDelayMilliseconds"] = 60000
        mappings.append(mapping)
    return mappings


class Cluster(Stack):
    def __init__(self):
        super().__init__(services=("hub", "hub-a", "hub-b", "mcp-servers", "provider"))
        self.project = f"kumonren-ha-{secrets.token_hex(6)}-drill"
        self.compose_files = (COMPOSE, COMPOSE.with_name("ha.yaml"),
                              HERE / "compose.yaml", HERE / "ha.yaml")
        self.settings.update(KUMONREN_CLAIM_SECONDS="45", KUMONREN_CONTEXT_TOKENS="100000",
                             KUMONREN_INPUT_PRICE="1000", KUMONREN_OUTPUT_PRICE="1000",
                             KUMONREN_TURN_REQUEST_LIMIT="10", KUMONREN_TURN_LIMIT_MICRO="5000",
                             KUMONREN_BUDGET_MICRO="10000")

    def environment(self):
        # The proof must never read another installation's services or volume roles.
        base = {k: v for k, v in os.environ.items()
                if not k.startswith(("COMPOSE_", "HA_", "KUMONREN_", "DATABASE_", "SANDBOX_"))}
        return base | self.settings

    def sql(self, statement, host="postgres"):
        return self.compose("exec", "-T", host, "psql", "-XAtq", "-U", "kumonren",
                            "-v", "ON_ERROR_STOP=1", text=statement).strip()

    def epoch(self):
        return int(self.sql("select epoch from jobs.leadership"))

    def leader(self):
        """Both hubs serve. The one that leads holds the lock of the election."""
        found = []

        def elected():
            found[:] = self.sql(LEADER).splitlines()
            return found

        until(elected, "leader")
        leaders = [member for member in ("hub-a", "hub-b")
                   if set(found) & set(self.addresses(member))]
        same((len(found), len(leaders)), (1, 1), f"one of the two hubs leads: {found}")
        return leaders[0]

    def serve(self, member, state):
        """Takes a hub out of the balancer with `maint` and back with `ready`. It runs on."""
        server = f"api/{member.removeprefix('hub-')}"
        said = self.compose("exec", "-T", "hub", "nc", "127.0.0.1", "9999",
                            text=f"set server {server} state {state}\n")
        same(said.strip(), "", f"{member} is {state}")

    def addresses(self, member):
        done = subprocess.run(
            ["docker", "inspect", "--format",
             "{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}",
             self.compose("ps", "--quiet", member).strip()],
            capture_output=True, text=True, check=True)
        return done.stdout.split()

    def synchronous(self):
        same(self.sql("select pg_is_in_recovery(), current_setting('synchronous_commit'), "
                      "sync_state from pg_stat_replication where state = 'streaming'"),
             "f|remote_apply|sync", "primary with one synchronous follower")
        same(self.sql("select pg_is_in_recovery()", "postgres-standby"), "t", "physical standby")

    def promote(self):
        env = self.environment() | {
            "COMPOSE_FILE": os.pathsep.join(map(str, self.compose_files)),
            "COMPOSE_ENV_FILES": str(self.files / "empty.env"),
            "COMPOSE_PROJECT_NAME": self.project,
        }
        done = subprocess.run(["sh", COMPOSE.with_name("ha-failover.sh"), "--proof"], env=env,
                              capture_output=True, text=True, timeout=240)
        check(done.returncode == 0, self.hidden(done.stdout + done.stderr))
        print(self.hidden(done.stdout).strip())


def events(turn, headers, after=0, through=None):
    stream = http.client.HTTPConnection("127.0.0.1", PORTS["SCENARIO_HUB_PORT"], timeout=10)
    try:
        cursor = {"accept": "text/event-stream"}
        if after:
            cursor["last-event-id"] = str(after)
        stream.request("GET", f"/api/v1/turns/{turn}/events", headers=headers | cursor)
        response = stream.getresponse()
        same(response.status, 200, "read the turn journal")
        rows = []
        number = None
        for line in response:
            if line.startswith(b"id:"):
                number = int(line[3:])
            if line.startswith(b"data:"):
                rows.append((number, json.loads(line[5:])))
                if through is not None and number == through:
                    break
                number = None
        return rows
    finally:
        stream.close()


def attempts(stack):
    return json.loads(stack.sql("""
        select json_agg(json_build_object(
            'step', case when split_part(r.request_id, '/', 2) like 'summary-%' then 'summary'
                         else substr(r.request_id, length(r.turn_id) + 2) end,
            'state', r.state, 'cost', c.cost_micro, 'maximum', r.maximum_micro
        ) order by r.sent_at)
        from usage.reservation r left join usage.charge c using (request_id)"""))


def requests():
    status, text = ask("SCENARIO_PROVIDER_PORT", "GET", "/__admin/requests")
    same(status, 200, "requests to the provider")
    return [json.loads(entry["request"]["body"])["messages"]
            for entry in reversed(json.loads(text)["requests"])
            if entry["request"]["url"] == "/v1/chat/completions"]


def effects(stack, seen):
    calls = [json.loads(request["body"])["params"] for request in reversed(seen())]
    same([(call["name"], call["arguments"]) for call in calls],
         [("find", {"id": 1}), ("find", {"id": 2}), ("slow", {"id": 3})],
         "two distinct reads and one approved send")
    same(stack.sql("""
        select state, call_id, result is null
        from approvals.request left join approvals.send using (turn_id, request_id)"""),
        "used|c3|t", "one used approval, one send without a result")
    same(stack.sql("select count(*) from history.event where kind = 'call_held'"),
         "1", "the engine held the call once")
    messages = requests()
    same(len(messages), 7, "provider attempts")
    for final in messages[-2:]:
        check(any(SUMMARY in (message.get("content") or "") for message in final),
              "the model did not receive the checkpoint")
        check(not any("Before the cut." in (message.get("content") or "") for message in final),
              "the model saw the original text instead of the checkpoint")
        [outcome] = [message["content"] for message in final if message.get("tool_call_id") == "c3"]
        check("outcome unknown" in outcome, f"the model got a fabricated outcome: {outcome}")


def drill(stack, seen):
    headers = {"authorization": f"Bearer {stack.settings['KUMONREN_TOKEN']}"}

    def post(path, body, expected):
        status, text = ask("SCENARIO_HUB_PORT", "POST", SESSION + path, body,
                           headers | {"idempotency-key": "recovery"})
        same(status, expected, f"{path}: {text}")

    def turn():
        status, text = ask("SCENARIO_HUB_PORT", "GET", SESSION, headers=headers)
        same(status, 200, "read the session")
        [message] = json.loads(text)["messages"]
        result = message.get("turn") or {}
        check(result.get("state") not in ("failed", "stopped"), f"turn interrupted: {result}")
        return result

    stack.synchronous()
    old = stack.leader()
    peer = "hub-b" if old == "hub-a" else "hub-a"
    # Both hubs serve, and the one that is not deposed would keep the result of a call.
    # The hub under test has to hold the approved call.
    stack.serve(peer, "maint")
    stack.compose("up", "--detach", "--no-deps", "engine")
    epoch = stack.epoch()

    post("/messages", {"text": "Find two customers, then ask before changing one."}, 202)
    until(lambda: turn().get("state") == "waiting", "the approval card", 60)
    waiting = turn()
    turn_id, card = waiting["turn_id"], waiting["approval"]
    same(card["tool"], "new/slow", "call awaiting permission")
    same(len(seen()), 2, "no send before approval")
    checkpoint = stack.sql("select body from history.event where kind = 'checkpoint'")
    check(SUMMARY in json.loads(checkpoint)["summary"], "no checkpoint before the loss")
    cursor = int(stack.sql("select max(sequence) from audit.event"))
    prefix = events(turn_id, headers, through=cursor)
    same(prefix[-1][0], cursor, "live stream cut at a durable position")

    post(f"/turns/{turn_id}/approvals/{card['id']}",
         {"decision": "approve", "action_digest": card["action_digest"]}, 200)
    until(lambda: len(seen()) == 3, "approved request at the slow receiver")
    stack.compose("kill", "engine")
    started = time.monotonic()
    result = stack.sql(FENCE)
    same(result.splitlines(), ["t", "K0001"], "the deposed writer's autocommit insert")
    until(lambda: old in stack.compose("ps", "--all", "--status", "exited", "--services").split(),
          "the deposed hub to exit")
    stack.serve(peer, "ready")
    next_epoch = stack.epoch()
    check(next_epoch > epoch, "leadership did not advance")
    stack.compose("up", "--detach", "--no-deps", "--no-recreate", old)
    until(lambda: ready(), "automatic takeover at the stable endpoint")
    same(stack.leader(), peer, "the original standby took over")
    print(f"ok: {old} fenced, {peer} serving epoch {next_epoch} in {time.monotonic()-started:.2f}s")

    # No release or new work: the lease expires without sending a notification.
    claim = stack.sql("select claim_number, lease_expires_at > now() from sessions.turn")
    same(claim, "2|t", "the interrupted claim is still live")
    stack.compose("up", "--detach", "--no-deps", "--no-recreate", "engine")
    until(lambda: len(requests()) == 6, "lease sweep and resumed model call", 85)
    stack.compose("kill", "engine")
    same(stack.sql("select claim_number from sessions.turn"), "3", "one reclaim after expiry")
    print(f"ok: the lease sweep recovered the held call in {time.monotonic()-started:.2f}s")
    in_flight = attempts(stack)
    same((in_flight[-1]["step"], in_flight[-1]["state"]), ("model-4", "sent"),
         "the last model request was still in flight")
    started = time.monotonic()
    stack.promote()
    stack.synchronous()
    # Both hubs serve before one of them leads.
    until(lambda: stack.epoch() > next_epoch, "newer epoch after promotion")
    same(attempts(stack), in_flight, "every admitted attempt survived the primary crash")
    same(stack.sql("select body from history.event where kind = 'checkpoint'"), checkpoint,
         "the paid checkpoint survived both failures")
    # A restart before the send timeout plus the adapter and save margins
    # must not permit a second send. Let that window close on the DB clock.
    until(lambda: stack.sql("""
        select clock_timestamp() - max(sent_at) > interval '26 seconds'
        from usage.reservation""") == "t", "the abandoned send deadline")
    stack.compose("up", "--detach", "--no-deps", "--no-recreate", "engine")
    until(lambda: turn()["state"] == "done", "the answer after promotion", 90)
    finished = turn()
    same(finished["turn_id"], turn_id, "the very same turn")
    check(FINAL in finished["answer"], "unexpected checked answer")
    same(stack.sql("select count(*) from sessions.answer"), "1", "one stored answer")
    resumed = events(turn_id, headers, after=cursor)
    check_events(turn_id, prefix, resumed, events(turn_id, headers))
    effects(stack, seen)
    check_cost(attempts(stack), finished["cost"])
    print(f"ok: after promotion in {time.monotonic()-started:.2f}s: one answer, "
          f"one approved send, contiguous journal, five charges and two full holds: {finished['cost']}")


def ready():
    try:
        return ask("SCENARIO_HUB_PORT", "GET", "/healthz", timeout=2)[0] == 200
    except OSError:
        return False
