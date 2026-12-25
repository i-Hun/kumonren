"""Offline runner guards: python3 -B -m unittest test_safety (from this directory)."""

import io
import json
import os
import subprocess
import tempfile
import threading
import unittest
from contextlib import redirect_stdout
from http.server import ThreadingHTTPServer
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

import agents
import meter
import run


class AdminTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.logs = Path(folder.name)
        self.enterContext(patch.dict(os.environ, {"DEEPSEEK_API_KEY": "offline-provider-key"}, clear=True))
        self.enterContext(patch.object(subprocess, "run", side_effect=self.docker))
        self.tokens = []
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), meter.Handler)
        self.addCleanup(self.server.server_close)
        self.enterContext(patch.object(meter.Handler, "meter", None))
        self.enterContext(patch.object(meter.Handler, "upstream", None))
        thread = threading.Thread(target=self.server.serve_forever, args=(0.01,))
        thread.start()
        self.addCleanup(thread.join)
        self.addCleanup(self.server.shutdown)

    def docker(self, args, **kwargs):
        if args[1] == "run":
            env = kwargs.get("env", os.environ)
            token = env.get("METER_ADMIN_TOKEN")
            self.tokens.append(token)
            for secret in (env["DEEPSEEK_API_KEY"], token):
                if secret:
                    self.assertNotIn(secret, " ".join(args))
            # Docker copies only the named variables into the meter.
            inside = {}
            for i, arg in enumerate(args):
                if arg == "--env":
                    name, equals, value = args[i + 1].partition("=")
                    inside[name] = value if equals else env[name]
            inside["METER_LOG"] = str(self.logs)
            inside["UPSTREAM_URL"] = "http://127.0.0.1:0"
            with patch.dict(os.environ, inside, clear=True), patch.object(meter, "ThreadingHTTPServer"):
                meter.main()
        return subprocess.CompletedProcess(args, 0, stdout="")

    def client(self):
        return agents.Meter("omp", self.server.server_port, 1000, self.logs)

    def test_only_runner_can_read_or_replace_task(self):
        with self.client() as client:
            client.open("original")
            for method in ("GET", "POST"):
                for auth in (None, "Bearer the-meter-has-the-key", "Bearer offline-provider-key"):
                    with self.subTest(method=method, auth=auth):
                        body = {"name": "other", "requests": 999, "micro": 999} if method == "POST" else None
                        with self.assertRaisesRegex(RuntimeError, "HTTP 40[13]"):
                            agents.http(method, client.url, body, {"authorization": auth} if auth else {})
            self.assertEqual(client.totals()["name"], "original")

    def test_upstream_rejection_cannot_pass_provider_key_to_agent(self):
        with self.client() as client:
            client.open("first")
            handler = SimpleNamespace(upstream=meter.Handler.upstream, headers={}, path="/chat/completions",
                                      meter=meter.Handler.meter, reply=MagicMock())
            with patch.object(meter.http.client, "HTTPConnection") as connection:
                reply = connection.return_value.getresponse.return_value
                reply.status = 401
                reply.read1.side_effect = [b'{"error":"rejected offline-provider-key"}', b""]
                exchange = meter.Exchange(handler, b"{}", False)
                exchange.run()
                exchange.finish()
            self.assertEqual(handler.reply.call_args.args[2], b'{"error":"rejected <key>"}')

    def test_pending_task_cannot_be_replaced_and_budget_is_not_a_reservation(self):
        with self.client() as client:
            client.open("first")
            counter = meter.Handler.meter
            task, number, reason = counter.admit(meter.MODEL)
            self.assertIsNone(reason)
            with self.assertRaisesRegex(RuntimeError, "HTTP 409"):
                client.open("second")
            counter.close(task, {"number": number, **dict.fromkeys(meter.SUMS, 0)}, 1000001, b"{}", b"{}")
            self.assertTrue(client.totals()["budget_used_up"])
            self.assertEqual(client.totals()["cost_micro"], 1000.001)
            self.assertIsNotNone(counter.admit(meter.MODEL)[2])

    def test_secret_is_per_meter_and_redacted_from_private_files(self):
        with self.client() as first:
            first.open("first")
        with self.client() as second:
            self.assertTrue(all(self.tokens))
            self.assertNotEqual(*self.tokens)
            self.assertNotIn("METER_ADMIN_TOKEN", os.environ)
            with self.assertRaisesRegex(RuntimeError, "HTTP 40[13]"):
                first.totals()
            second.open("second")
            counter = meter.Handler.meter
            task, number, _ = counter.admit(meter.MODEL)
            text = f"{self.tokens[-1]} offline-provider-key"
            counter.close(task, {"number": number, "problem": text, **dict.fromkeys(meter.SUMS, 0)},
                          0, text.encode(), text.encode())
            for path in (self.logs / "requests.jsonl", self.logs / "bodies/second-1.json"):
                saved = path.read_text()
                self.assertNotIn(self.tokens[-1], saved)
                self.assertNotIn("offline-provider-key", saved)


class RunnerTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.options = SimpleNamespace(logs=folder.name, out=Path(folder.name) / "public.jsonl", agent="omp", profile=None,
                                       budget_micro=10, task=["first", "second", "third"])
        self.enterContext(patch.dict(os.environ, {"DEEPSEEK_API_KEY": "offline-provider-key"}, clear=True))
        self.enterContext(patch.object(subprocess, "run", side_effect=AssertionError("unexpected subprocess")))
        self.enterContext(patch.object(run.stack, "build_image"))
        self.enterContext(patch.object(run, "create_network"))
        self.network = self.enterContext(patch.object(run, "docker"))
        self.enterContext(patch.object(run, "importlib")).import_module.return_value.PROMPT = "offline"
        self.agent = self.enterContext(patch.dict(run.AGENTS, {"omp": MagicMock()}))["omp"]
        self.agent.missing.return_value = None
        self.agent.name = "omp"
        active = self.agent.return_value.__enter__.return_value
        active.version.return_value = "offline"
        self.attempts = []

        def attempt(task, prompt):
            self.attempts.append(task)
            return {"solved": True, "reason": None, "end": 0, "failure": None, "seconds": 1}

        active.attempt.side_effect = attempt
        self.counter = self.enterContext(patch.object(run, "Meter"))
        self.client = self.counter.return_value.__enter__.return_value
        self.client.settled.side_effect = lambda: agents.Meter.settled(self.client)
        self.client.totals.side_effect = self.totals
        self.clock = self.enterContext(patch.object(agents, "time"))
        self.elapsed = 0
        self.clock.monotonic.side_effect = lambda: self.elapsed
        self.clock.sleep.side_effect = self.advance
        self.budget_used_up = False
        self.pending_until = 0

    def advance(self, seconds):
        self.elapsed += seconds

    def totals(self):
        if not self.attempts:
            return {"budget_used_up": False, "all_cost_micro": 0}
        second = self.attempts[-1] == "second"
        return {"name": self.attempts[-1], "budget_used_up": second and self.budget_used_up,
                "running": int(second and self.elapsed < self.pending_until), "requests": 2,
                "cost_micro": 12 if second and self.budget_used_up else 1, "prompt_tokens": 42}

    def compare(self):
        with redirect_stdout(io.StringIO()) as output:
            status = run.run(self.options)
        self.agent.return_value.__exit__.assert_called_once()
        self.counter.return_value.__exit__.assert_called_once()
        self.network.assert_called_once_with("network", "rm", run.NETWORK)
        rows = [json.loads(line) for line in self.options.out.read_text().splitlines()]
        return status, rows, output.getvalue()

    def check_stop(self):
        status, rows, output = self.compare()
        self.assertEqual(self.attempts, ["first", "second"])
        self.assertEqual([row["task"] for row in rows], ["first"])
        self.assertNotEqual(status, 0)
        self.assertIn("solved: 1 of 1", output)
        self.assertNotIn("second: solved", output)
        self.assertIn("second", output)
        logs, = self.options.out.parent.glob("omp-*")
        self.assertEqual(logs.stat().st_mode & 0o077, 0)
        return json.loads((logs / "incomplete.json").read_text())["meter"]

    def test_rows_record_the_model_and_no_profile_for_omp(self):
        self.options.task = ["first"]
        _, rows, _ = self.compare()
        self.assertEqual((rows[0]["model"], rows[0]["profile"]), ("deepseek-flash", None))

    def test_rows_record_the_profile_of_kumonren(self):
        kumonren = self.enterContext(patch.dict(run.AGENTS, {"kumonren": self.agent}))["kumonren"]
        kumonren.name = "kumonren"
        self.options.agent, self.options.profile, self.options.task = "kumonren", "free", ["first"]
        _, rows, _ = self.compare()
        self.assertEqual((rows[0]["model"], rows[0]["profile"]), ("deepseek-flash", "free"))
        self.assertEqual(kumonren.call_args.args[2:], ("free",))

    def test_profile_is_for_kumonren_and_required_there(self):
        for agent, profile in (("kumonren", None), ("omp", "free"), ("omp", "guided")):
            self.options.agent, self.options.profile = agent, profile
            with self.subTest(agent=agent, profile=profile):
                with self.assertRaisesRegex(SystemExit, "--profile"):
                    run.run(self.options)
        self.counter.assert_not_called()
        self.assertFalse(self.options.out.exists())

    def test_the_profile_sets_the_stack(self):
        for profile in ("free", "guided"):
            self.assertEqual(run.stack.Stack(profile).settings["KUMONREN_MODEL_PROFILE"], profile)

    def test_duplicate_tasks_rejected_before_startup(self):
        self.options.task = ["first", "second", "first"]
        with self.assertRaisesRegex(SystemExit, "duplicate"):
            run.run(self.options)
        self.counter.assert_not_called()
        self.agent.assert_not_called()
        self.assertFalse(self.options.out.exists())

    def checker(self, *results):
        agent = agents.Agent(self.client, Path(self.options.logs))
        agent.fresh = MagicMock()
        agent.with_task = lambda task, action: action
        agent.must = MagicMock()
        agent.ask = MagicMock(return_value={"end": 0, "failure": None})
        agent.restart = MagicMock()
        agent.execute = MagicMock(side_effect=results)
        self.client.open.side_effect = self.attempts.append
        self.agent.return_value.__enter__.return_value.attempt.side_effect = agent.attempt
        return agent

    def test_checker_refusal_and_success_are_both_scored(self):
        self.options.task = ["first", "second"]
        self.checker((1, "not solved"), (0, ""))
        status, rows, _ = self.compare()
        self.assertEqual(status, 0)
        self.assertEqual([(row["solved"], row["reason"]) for row in rows], [(False, "not solved"), (True, None)])

    def check_failure(self, reason, opened=True):
        status, rows, output = self.compare()
        self.assertNotEqual(status, 0)
        self.assertEqual([row["task"] for row in rows], ["first"])
        self.assertEqual(self.attempts, ["first", "second"] if opened else ["first"])
        self.assertEqual(self.client.settled.call_count, 2)
        self.assertIn("solved: 1 of 1", output)
        partial, = self.options.out.parent.glob("omp-*/incomplete.json")
        text = partial.read_text()
        self.assertNotIn("offline-provider-key", output + text + self.options.out.read_text())
        record = json.loads(text)
        self.assertEqual(record["task"], "second")
        self.assertIn(reason, record["reason"])
        if opened:
            self.assertEqual(record["meter"]["prompt_tokens"], 42)
        else:
            self.assertNotIn("prompt_tokens", record["meter"])

    def test_checker_error_is_not_a_refusal(self):
        self.checker((0, ""), (2, "offline-provider-key"))
        self.check_failure("checker")

    def test_checker_timeout_is_not_a_refusal(self):
        self.checker((0, ""), ("timeout", "offline-provider-key"))
        self.check_failure("timeout")

    def test_unexpected_checker_exit_cannot_score(self):
        self.checker((0, ""), (137, "offline-provider-key"))
        self.check_failure("checker")

    def test_checker_transport_failure_settles_without_exception_text(self):
        self.checker((0, ""), OSError("offline-provider-key"))
        self.check_failure("infrastructure")

    def test_setup_failure_does_not_reuse_preceding_task_usage(self):
        agent = self.checker((0, ""))
        agent.fresh.side_effect = [None, RuntimeError("offline-provider-key")]
        self.check_failure("infrastructure", opened=False)

    def test_version_setup_failure_is_private(self):
        self.agent.return_value.__enter__.return_value.version.side_effect = RuntimeError("offline-provider-key")
        status, rows, output = self.compare()
        self.assertNotEqual(status, 0)
        self.assertEqual(rows, [])
        self.client.settled.assert_called_once()
        partial, = self.options.out.parent.glob("omp-*/incomplete.json")
        self.assertEqual(json.loads(partial.read_text())["task"], "first")
        self.assertNotIn("offline-provider-key", output + partial.read_text())

    def test_empty_budget_starts_and_removes_nothing(self):
        self.options.budget_micro = 0
        with redirect_stdout(io.StringIO()):
            self.assertEqual(run.run(self.options), 3)
        self.assertEqual(self.options.out.read_text(), "")
        self.network.assert_not_called()
        self.counter.assert_not_called()
        self.agent.assert_not_called()

    def test_first_task_uses_up_budget_without_a_public_row(self):
        self.client.settled.side_effect = [dict(name="first", budget_used_up=True, running=0, cost_micro=10)]
        status, rows, output = self.compare()
        self.assertEqual((status, rows, self.attempts), (3, [], ["first"]))
        self.assertIn("solved: 0 of 0", output)

    def test_missing_settlement_fields_cannot_certify_a_score(self):
        self.options.task = ["first", "second"]
        self.client.settled.side_effect = [dict(name="first", budget_used_up=False, running=0, cost_micro=1),
                                           dict(name="second", cost_micro=4)]
        self.assertEqual(self.check_stop()["cost_micro"], 4)

    def test_budget_crossing_is_private_not_a_score(self):
        self.budget_used_up = True
        self.assertEqual(self.check_stop()["cost_micro"], 12)

    def test_still_pending_stops_with_partial_usage(self):
        self.pending_until = float("inf")
        partial = self.check_stop()
        self.assertEqual((partial["running"], partial["prompt_tokens"]), (1, 42))
        self.assertGreaterEqual(self.elapsed, meter.UPSTREAM_SECONDS)

    def test_slow_reply_can_settle_before_upstream_timeout(self):
        self.pending_until = meter.UPSTREAM_SECONDS - 1
        status, rows, _ = self.compare()
        self.assertEqual(status, 0)
        self.assertEqual([row["unfinished_requests"] for row in rows], [0, 0, 0])

    def test_lost_meter_is_not_a_zero_cost_result(self):
        self.client.settled.side_effect = [dict(name="first", budget_used_up=False, running=0, cost_micro=1),
                                           RuntimeError("unreachable")]
        self.check_stop()


class TimeoutTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.logs = Path(folder.name)
        self.enterContext(patch.dict(os.environ, {"OMP_BINARY": "offline"}, clear=True))
        self.process = self.enterContext(patch.object(subprocess, "run"))
        self.docker = self.enterContext(patch.object(agents, "docker"))

    def test_omp_timeout_restarts_before_check_and_removes_sandbox(self):
        with agents.OhMyPi(MagicMock(), self.logs) as agent:
            agent.fresh = MagicMock()
            agent.must = MagicMock()
            agent.with_task = lambda task, action: action
            self.process.side_effect = [subprocess.TimeoutExpired("exec", agents.TASK_SECONDS),
                                        subprocess.CompletedProcess([], 0, stdout=b"")]

            def restart(*args):
                if args[0] == "restart":
                    self.assertEqual(self.process.call_count, 1)

            self.docker.side_effect = restart
            result = agent.attempt("first", "offline")
            self.assertEqual(result["end"], "timeout")
            self.assertTrue(result["solved"])
            self.assertEqual(self.process.call_args_list[0].kwargs["timeout"], agents.TASK_SECONDS)
        self.assertEqual([call.args[0] for call in self.docker.call_args_list], ["restart", "rm"])

    def test_compose_ignores_inherited_sandbox_access_and_idle_limit(self):
        with patch.dict(os.environ, {"SANDBOX_HOSTS": "external.example", "SANDBOX_IDLE_SECONDS": "10"}):
            stack = run.stack.Stack("guided")
            stack.env_file = stack.rendered = self.logs
            self.process.return_value.returncode = 0
            stack.compose("config")
        env = self.process.call_args.kwargs["env"]
        self.assertEqual((env["SANDBOX_HOSTS"], env["SANDBOX_IDLE_SECONDS"]), ("", "1800"))

    def test_unconfirmed_stop_does_not_quote_the_exception(self):
        agent = agents.Agent(MagicMock(), self.logs)
        agent.fresh = agent.must = agent.with_task = MagicMock()
        agent.ask = MagicMock(side_effect=RuntimeError("offline-provider-key"))
        with self.assertRaises(agents.UnconfirmedStop) as caught:
            agent.attempt("first", "offline")
        self.assertNotIn("offline-provider-key", str(caught.exception))

    def test_failed_meter_start_removes_its_container(self):
        self.docker.side_effect = ["", "", RuntimeError("network unavailable"), ""]
        with self.assertRaisesRegex(RuntimeError, "network unavailable"):
            with agents.Meter("omp", 0, 1, self.logs):
                self.fail("meter should not have started")
        self.docker.assert_called_with("rm", "--force", "meter-omp")

    def test_kumonren_still_stopping_cannot_be_checked(self):
        agent = agents.Kumonren(MagicMock(), self.logs)
        agent.stack = MagicMock()
        agent.ended = MagicMock(side_effect=[{"state": "running", "turn_id": "turn"}, {"state": "stopping"}])
        agent.fresh = agent.must = agent.with_task = agent.restart = MagicMock()
        agent.execute = MagicMock(return_value=(0, ""))
        with self.assertRaisesRegex(RuntimeError, "still stopping"):
            agent.attempt("first", "offline")
        agent.stack.stop.assert_called_once_with("compare-first", "turn")
        agent.execute.assert_not_called()
        self.assertEqual(json.loads((self.logs / "first.json").read_text())["state"], "stopping")

    def restarting(self, *answers):
        """A Kumonren whose database gives these pending operations, and what it did."""
        agent = agents.Kumonren(MagicMock(), self.logs)
        agent.stack = MagicMock()
        done = []
        rows = iter(answers)

        def pending(sql):
            found = next(rows)
            done.append("pending" if found else "settled")
            return found

        agent.stack.rows.side_effect = pending
        agent.launcher = lambda method, path="", *_: done.append(f"{method} {path}".strip())
        agent.must = MagicMock()
        return agent, done

    def test_kumonren_starts_only_after_the_pending_operation_is_gone(self):
        agent, done = self.restarting([{"operation_id": "one"}], [])
        with patch.object(agents, "time") as clock:
            clock.monotonic.return_value = 0
            agent.restart()
        self.assertEqual(done, ["POST /stop", "pending", "settled", "PUT"])

    def test_kumonren_never_starts_while_an_operation_stays_unsettled(self):
        agent, done = self.restarting(*[[{"operation_id": "one"}]] * 200)
        with patch.object(agents, "time") as clock:
            now = [0]
            clock.monotonic.side_effect = lambda: now[0]
            clock.sleep.side_effect = lambda seconds: now.__setitem__(0, now[0] + seconds)
            with self.assertRaisesRegex(RuntimeError, "unsettled"):
                agent.restart()
        self.assertNotIn("PUT", done)
        self.assertTrue(60 < now[0] <= 95, now[0])


if __name__ == "__main__":
    unittest.main()
