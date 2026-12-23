#!/usr/bin/env python3
"""A counting proxy in front of the model API. It holds the key and the limits.

Both agents get the same model, the same limits and the same count, whatever they
write about themselves. Environment: UPSTREAM_URL, DEEPSEEK_API_KEY,
METER_ADMIN_TOKEN, METER_BUDGET_MICRO for the whole life of the process, METER_LOG, METER_PORT.
"""

import http.client
import json
import os
import re
import secrets
import threading
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

MODEL = "deepseek-flash"
# Thousandths of a microdollar for one token, off-peak, so that sums are exact:
# $0.003, $0.15 and $0.60 for a million tokens. Read from
# https://api-docs.deepseek.com/quick_start/pricing on 22 December 2026.
CACHED, INPUT, OUTPUT = 3, 150, 600
PEAK_FACTOR = 2
PEAK_HOURS = (*range(1, 4), *range(6, 10))  # UTC, Monday to Friday
# For a lost reply to a request that did not say how long it may be.
UNKNOWN_MAX_TOKENS = 32768
UPSTREAM_SECONDS = 600
SUMS = ("prompt_tokens", "cached_tokens", "completion_tokens", "reasoning_tokens", "tool_calls")
OWN_HEADERS = {
    "authorization", "host", "connection", "content-length", "transfer-encoding", "accept-encoding", "keep-alive",
}


def is_peak(moment):
    return moment.weekday() < 5 and moment.hour in PEAK_HOURS


class Task:
    def __init__(self, name, requests, micro):
        self.name, self.requests, self.micro = name, requests, micro
        self.sent = self.refused = self.running = self.spent = 0
        self.sums = dict.fromkeys(SUMS, 0)


class Meter:
    """Counts. `spent` is in thousandths of a microdollar."""

    def __init__(self, budget_micro, folder, key, admin_token):
        if not admin_token or admin_token == key:
            raise ValueError("a separate meter admin token is required")
        self.admin_token = admin_token
        self.budget, self.folder, self.key = budget_micro * 1000, Path(folder), key
        self.lock = threading.Lock()
        self.task, self.names, self.spent = None, set(), 0
        (self.folder / "bodies").mkdir(parents=True, exist_ok=True)

    def open(self, name, requests, micro):
        """Do not overwrite logs or lose track of a request still being counted."""
        with self.lock:
            if self.task and self.task.running:
                return "upstream_pending"
            if name in self.names:
                return "name_was_used"
            self.names.add(name)
            self.task = Task(name, requests, micro)
            return None

    def totals(self):
        with self.lock:
            task = self.task
            found = {"budget_used_up": self.spent >= self.budget, "all_cost_micro": self.spent / 1000}
            if task:
                found |= {"name": task.name, "requests": task.sent, "refused": task.refused,
                          "running": task.running, "cost_micro": task.spent / 1000, **task.sums}
            return found

    def admit(self, model):
        """(task, number of the request, None) or (task, None, why not)."""
        with self.lock:
            task = self.task
            reason = (
                "no open task" if not task
                else f"only {MODEL} is allowed" if model != MODEL
                else "the requests of the task are used up" if task.sent >= task.requests
                else "the money of the task is used up" if task.spent >= task.micro * 1000
                else "the whole budget is used up" if self.spent >= self.budget else None)
            if reason:
                if task:
                    task.refused += 1
                self.write({"task": task and task.name, "started": now().isoformat(), "refused": reason,
                            "model": model})
                return task, None, reason
            task.sent += 1
            task.running += 1
            return task, task.sent, None

    def close(self, task, line, cost, request, reply):
        """The end of one request that was admitted."""
        text = self.hide(reply.decode("utf-8", "replace"))
        body = {"request": parsed(request), "reply": parsed(text)}
        (self.folder / "bodies" / f"{task.name}-{line['number']}.json").write_text(
            self.hide(json.dumps(body, ensure_ascii=False)), encoding="utf-8")
        with self.lock:
            task.running -= 1
            task.spent += cost
            self.spent += cost
            for name in SUMS:
                task.sums[name] += line[name]
            self.write(line)

    def write(self, line):
        with open(self.folder / "requests.jsonl", "a", encoding="utf-8") as file:
            file.write(self.hide(json.dumps(line, ensure_ascii=False)) + "\n")

    def hide(self, text):
        return text.replace(self.key, "<key>").replace(self.admin_token, "<admin>")


def now():
    return datetime.now(timezone.utc)


def parsed(text):
    try:
        return json.loads(text)
    except ValueError:
        return text if isinstance(text, str) else text.decode("utf-8", "replace")


def replies(text, stream):
    """The JSON objects of a reply: one, or one for each event of a stream."""
    if not stream:
        found = [parsed(text)]
    else:
        lines = (line.strip() for line in text.splitlines())
        found = [parsed(line[5:].strip()) for line in lines if line.startswith("data:")]
    return [item for item in found if isinstance(item, dict)]


def read_reply(text, stream):
    """Usage, reason of the end and number of tool calls."""
    usage, finish, calls = None, None, 0
    seen = set()
    for item in replies(text, stream):
        usage = item.get("usage") or usage
        for choice in item.get("choices") or []:
            finish = choice.get("finish_reason") or finish
            made = (choice.get("delta" if stream else "message") or {}).get("tool_calls") or []
            if stream:
                # One call comes in many pieces with the same index.
                seen.update((choice.get("index"), call.get("index")) for call in made)
            else:
                calls += len(made)
    return usage, finish, calls + len(seen)


def count(usage, request_bytes, max_tokens):
    """Tokens of a reply with status 200, and whether they are only the most possible."""
    if not usage:
        most = UNKNOWN_MAX_TOKENS if max_tokens is None else max_tokens
        return {"prompt_tokens": request_bytes, "cached_tokens": 0, "completion_tokens": most,
                "reasoning_tokens": 0}, True
    cached = usage.get("prompt_cache_hit_tokens")
    if cached is None:
        cached = (usage.get("prompt_tokens_details") or {}).get("cached_tokens")
    details = usage.get("completion_tokens_details") or {}
    return {"prompt_tokens": usage["prompt_tokens"], "cached_tokens": cached or 0,
            "completion_tokens": usage["completion_tokens"],
            "reasoning_tokens": details.get("reasoning_tokens") or 0}, False


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    disable_nagle_algorithm = True
    meter = upstream = None

    def log_message(self, *arguments):
        pass

    def authorized(self):
        values = self.headers.get_all("authorization", [])
        expected = f"Bearer {self.meter.admin_token}".encode()
        return len(values) == 1 and secrets.compare_digest(values[0].encode(), expected)

    def do_GET(self):
        if self.path != "/admin/task":
            return self.answer(404, {"error": {"code": "not_found"}})
        if not self.authorized():
            return self.answer(403, {"error": {"code": "forbidden"}})
        self.answer(200, self.meter.totals())

    def do_POST(self):
        if self.path == "/admin/task" and not self.authorized():
            self.close_connection = True  # The request body has not been consumed.
            return self.answer(403, {"error": {"code": "forbidden"}})
        try:
            body = self.rfile.read(int(self.headers["content-length"]))
        except (TypeError, ValueError):
            self.close_connection = True
            return self.answer(411, {"error": {"code": "length_required"}})
        if self.path == "/admin/task":
            return self.open_task(parsed(body))
        if not urlsplit(self.path).path.endswith("/chat/completions"):
            return self.answer(404, {"error": {"code": "not_found"}})
        request = parsed(body)
        request = request if isinstance(request, dict) else {}
        task, number, reason = self.meter.admit(request.get("model"))
        if reason:
            error = {"code": "compare_limit", "type": "invalid_request_error", "message": reason}
            return self.answer(400, {"error": error})
        return self.forward(task, number, request, body)

    def open_task(self, asked):
        try:
            name, requests, micro = str(asked["name"]), int(asked["requests"]), int(asked["micro"])
        except (TypeError, KeyError, ValueError):
            name = ""
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", name):
            return self.answer(422, {"error": {"code": "invalid_task"}})
        if conflict := self.meter.open(name, requests, micro):
            return self.answer(409, {"error": {"code": conflict}})
        return self.answer(200, self.meter.totals())

    def answer(self, status, value):
        self.reply(status, "application/json", json.dumps(value).encode())

    def reply(self, status, kind, body):
        self.send_response(status)
        self.send_header("content-type", kind)
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def forward(self, task, number, request, body):
        """Sends one request on. Whatever happens, it is counted."""
        stream = bool(request.get("stream"))
        limit = request.get("max_tokens", request.get("max_completion_tokens"))
        messages = request.get("messages")
        started, clock = now(), time.monotonic()
        exchange = Exchange(self, body, stream)
        try:
            exchange.run()
        finally:
            text = b"".join(exchange.parts)
            usage, finish, calls = read_reply(text.decode("utf-8", "replace"), stream)
            tokens, missing = dict.fromkeys(SUMS, 0), False
            # A request with an unknown outcome may have been paid like a lost reply.
            if exchange.status == 200 or (exchange.sent and exchange.status is None):
                tokens, missing = count(usage, len(body), limit)
            line = {
                "task": task.name, "number": number, "started": started.isoformat(),
                "seconds": round(time.monotonic() - clock, 3), "status": exchange.status, "stream": stream,
                "max_tokens": limit, "reasoning_effort": request.get("reasoning_effort"),
                "thinking": request.get("thinking"),
                "messages": len(messages) if isinstance(messages, list) else None,
                "finish_reason": finish, **tokens, "tool_calls": calls,
            }
            cost = (line["cached_tokens"] * CACHED + (line["prompt_tokens"] - line["cached_tokens"]) * INPUT
                    + line["completion_tokens"] * OUTPUT) * (PEAK_FACTOR if is_peak(started) else 1)
            line["cost_micro"] = cost / 1000
            if missing:
                line["usage_missing"] = True
            if exchange.problem:
                line["problem"] = exchange.problem
            if exchange.status != 200:
                line["error"] = self.meter.hide(text.decode("utf-8", "replace"))[:500]
            self.meter.close(task, line, cost, body, text)
        exchange.finish()


class Exchange:
    """One request to upstream and its reply to the client."""

    def __init__(self, handler, body, stream):
        self.handler, self.body, self.stream = handler, body, stream
        self.parts, self.status, self.kind = [], None, "application/json"
        self.sent, self.problem, self.client_left = False, None, False

    def run(self):
        address = urlsplit(self.handler.upstream)
        secure = address.scheme == "https"
        kind = http.client.HTTPSConnection if secure else http.client.HTTPConnection
        connection = kind(address.netloc, timeout=UPSTREAM_SECONDS)
        # A packed reply could not be counted, so it is asked for unpacked.
        headers = {name: value for name, value in self.handler.headers.items() if name.lower() not in OWN_HEADERS}
        headers |= {"authorization": f"Bearer {self.handler.meter.key}", "accept-encoding": "identity"}
        try:
            connection.connect()
            self.sent = True
            connection.request("POST", address.path.rstrip("/") + self.handler.path, self.body, headers)
            response = connection.getresponse()
            self.status, self.kind = response.status, response.getheader("content-type", self.kind)
            self.stream = self.stream and self.status == 200
            if self.stream:
                self.to_client(self.start_stream)
            # `read1` gives what is there and does not wait for more. A client that
            # left does not end this: what upstream sends is paid.
            while part := response.read1(65536):
                self.parts.append(part)
                if self.stream:
                    self.to_client(self.handler.wfile.write, b"%x\r\n%b\r\n" % (len(part), part))
        except (OSError, http.client.HTTPException) as error:
            self.problem = f"{type(error).__name__}: {error}"
        finally:
            connection.close()

    def start_stream(self):
        self.handler.send_response(200)
        self.handler.send_header("content-type", self.kind)
        self.handler.send_header("transfer-encoding", "chunked")
        self.handler.end_headers()

    def to_client(self, write, *arguments):
        if not self.client_left:
            try:
                write(*arguments)
            except OSError:
                self.client_left = self.handler.close_connection = True

    def finish(self):
        """The rest of the reply, after the request was counted."""
        if self.stream and self.status == 200:
            if self.problem:
                # Without its last chunk the client sees that the reply broke off.
                self.handler.close_connection = True
            else:
                self.to_client(self.handler.wfile.write, b"0\r\n\r\n")
        elif self.problem:
            body = json.dumps({"error": {"code": "upstream_failed"}}).encode()
            self.to_client(self.handler.reply, 502, "application/json", body)
        else:
            body = b"".join(self.parts)
            if self.status != 200:
                # An upstream rejection can quote the credential it rejected.
                body = self.handler.meter.hide(body.decode("utf-8", "replace")).encode()
            self.to_client(self.handler.reply, self.status, self.kind, body)


def main():
    Handler.upstream = os.environ.get("UPSTREAM_URL", "https://api.deepseek.com")
    Handler.meter = Meter(
        int(os.environ["METER_BUDGET_MICRO"]), os.environ["METER_LOG"], os.environ["DEEPSEEK_API_KEY"],
        os.environ["METER_ADMIN_TOKEN"])
    ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("METER_PORT", "8080"))), Handler).serve_forever()


if __name__ == "__main__":
    main()
