"""Offline checks of the Jaeger reader and the disposable Compose boundary."""

import io
import os
import subprocess
import sys
import unittest
from contextlib import redirect_stderr, redirect_stdout
from unittest.mock import patch

import traces
from stack import HERE, Stack


class TraceTest(unittest.TestCase):
    def setUp(self):
        self.turn = {"turn_id": "turn-1", "state": "failed", "code": "model_no_answer",
                     "cost": {"settled_micro": 0, "held_micro": 700}}
        self.trace_id = "974cad2dd603827b06e9e6affa3de03d"
        self.spans = []
        self.add_span("invoke_agent", "failed", {
            "kumonren.turn.id": "turn-1", "gen_ai.conversation.id": "6a840baf5d8c3ff241688aeb14546e65",
            "kumonren.turn.cost_micro": 0, "error.type": "model_no_answer",
        })
        for _ in range(3):
            self.add_span("chat", "unknown", {"gen_ai.request.model": "synthetic-model"})
        self.enterContext(patch.object(traces, "lookup", return_value=[{"traceID": self.trace_id, "spans": self.spans}]))

    def add_span(self, operation, outcome, tags):
        fields = {"gen_ai.operation.name": operation, "kumonren.outcome": outcome} | tags
        self.spans.append({
            "operationName": operation, "traceID": self.trace_id, "spanID": str(len(self.spans) + 1),
            "startTime": 1, "duration": 42,
            "references": [{"refType": "CHILD_OF", "spanID": "1", "traceID": self.trace_id}] if self.spans else [],
            "tags": [{"key": key, "value": value} for key, value in fields.items()],
        })

    def verify(self):
        with redirect_stdout(io.StringIO()) as output:
            traces.verify(self.turn, "s-1", "private-marker")
        return output.getvalue()

    def test_timeout_is_not_a_price(self):
        output = self.verify()
        self.assertIn(f"/trace/{self.trace_id}", output)
        self.assertIn("unknown", output)
        self.assertNotIn("700", output)
        self.assertNotIn("0 microdollars", output)
        for key in ("kumonren.cost_micro", "gen_ai.usage.input_tokens", "gen_ai.usage.output_tokens"):
            with self.subTest(key=key), self.assertRaises(AssertionError):
                self.spans[1]["tags"].append({"key": key, "value": 0})
                self.verify()
            self.spans[1]["tags"].pop()

    def test_failed_trace_must_match_the_timeout_and_remain_text_free(self):
        for key, value in (("error.type", "other"), ("kumonren.outcome", "done"),
                           ("gen_ai.input.messages", ""), ("other", "private-marker"), ("other", "s-1")):
            with self.subTest(key=key), self.assertRaises(AssertionError):
                self.spans[0]["tags"].append({"key": key, "value": value})
                self.verify()
            self.spans[0]["tags"].pop()

    def test_jaeger_uses_the_tool_name_not_the_provider_alias(self):
        self.turn = {"turn_id": "turn-1", "state": "done", "cost": {"settled_micro": 1250, "held_micro": 0}}
        self.spans.clear()
        self.add_span("invoke_agent", "done", {
            "kumonren.turn.id": "turn-1", "gen_ai.conversation.id": "6a840baf5d8c3ff241688aeb14546e65",
            "kumonren.turn.cost_micro": 1250,
        })
        for cost in (440, 810):
            self.add_span("chat", "answered", {"gen_ai.request.model": "synthetic-model",
                                                "gen_ai.response.model": "synthetic-model", "kumonren.cost_micro": cost})
            self.add_span("execute_tool", "returned", {"gen_ai.tool.name": "atlas.read"})
        self.assertIn("1250 microdollars", self.verify())
        self.spans[-1]["tags"][-1]["value"] = "atlas_read"
        with self.assertRaises(AssertionError):
            self.verify()


class IsolationTest(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch.dict(os.environ, {
            "COMPOSE_PROJECT_NAME": "other", "COMPOSE_FILE": "other.yaml", "COMPOSE_ENV_FILES": ".env",
            "KUMONREN_AUDIT_URL": "outside", "KUMONREN_TRACES_TEXTS": "on", "KUMONREN_MODEL_URL": "outside",
            "HEXPM_READ_API_KEY": "private", "SANDBOX_HOSTS": "outside",
        }))
        self.process = self.enterContext(patch.object(subprocess, "run", return_value=subprocess.CompletedProcess(
            [], 0, stdout="private logs", stderr="private stderr")))

    def test_only_the_probe_is_isolated(self):
        with Stack(traces.SETTINGS, traces=True) as probe:
            self.assertEqual(probe.env_file.read_bytes(), b"")
        for call in self.process.call_args_list:
            command, env = call.args[0], call.kwargs["env"]
            self.assertIn(str(HERE / "traces.yaml"), command)
            self.assertNotIn("kumonren-scenario", command)
            self.assertEqual(command[command.index("--env-file") + 1], str(probe.env_file))
            self.assertEqual(env["KUMONREN_MODEL_URL"], "http://provider:8080/v1")
            self.assertFalse(set(env) & {"COMPOSE_FILE", "COMPOSE_PROJECT_NAME", "COMPOSE_ENV_FILES", "KUMONREN_AUDIT_URL",
                                         "KUMONREN_TRACES_TEXTS", "HEXPM_READ_API_KEY", "SANDBOX_HOSTS"})
        with Stack(traces.SETTINGS):
            command = self.process.call_args.args[0]
            self.assertIn("kumonren-scenario", command)
            self.assertNotIn(str(HERE / "traces.yaml"), command)
            self.assertEqual(self.process.call_args.kwargs["env"]["KUMONREN_AUDIT_URL"], "outside")

    def test_probe_never_prints_a_log_tail_or_provider_error(self):
        with (patch.object(sys, "argv", ["traces.py"]), patch.object(traces, "exercise", side_effect=RuntimeError("private reply")),
              redirect_stderr(io.StringIO()) as err, redirect_stdout(io.StringIO()) as out,
              self.assertRaises(SystemExit) as failure):
            traces.main()
        self.assertNotIn("private", str(failure.exception) + err.getvalue() + out.getvalue())
        self.assertFalse(any("logs" in call.args[0] for call in self.process.call_args_list))
        self.process.return_value.returncode = 1
        with self.assertRaises(RuntimeError) as failed, Stack(traces.SETTINGS, traces=True):
            self.fail("startup should have failed")
        self.assertNotIn("private", str(failed.exception))
