"""Two shipped engines, one turn and a hint shared by every idle worker pool."""

import threading
import time

from stack import Hub, Refused, check, engine


class Signals(Hub):
    def __init__(self):
        super().__init__([])
        self.changed = threading.Condition(self.lock)
        self.current = {"work": "initial-work", "stop": "initial-stop"}
        self.polls = self.waiting_count = 0
        self.stopping = set()
        self.renewed = []
        self.stopped = []

    def wake(self, kind):
        self.current[kind] += "+"
        self.changed.notify_all()

    def __exit__(self, *args):
        with self.lock:
            self.wake("work")
        super().__exit__(*args)

    def script(self, path, headers, body):
        if path == "/internal/v1/turns/signals":
            check(headers["Authorization"] == "Bearer test-engine", "wrong poll credential")
            check(body.keys() == self.current.keys(), "unexpected poll fields")
            self.polls += 1
            self.waiting_count += 1
            try:
                self.changed.wait_for(lambda: body != self.current, timeout=20)
                return self.current.copy(), None
            finally:
                self.waiting_count -= 1

        _, turn, action = path.rsplit("/", 2)
        if action in ("renew", "stopped"):
            check(headers["Authorization"] == "Bearer " + self.owners[turn], "wrong owner")
            check(time.monotonic() < self.expiry[turn], "lease expired")
            if action == "stopped":
                check(turn in self.renewed, "acted on a hint without a renewal")
                self.stopped.append(turn)
                del self.owners[turn]
                return {"state": "stopped"}, None
            if turn in self.stopping:
                self.renewed.append(turn)
                return Refused(409, "turn_stopped"), None

        reply, gate = super().script(path, headers, body)
        if action == "claim" and reply is not None:
            reply["sandbox"] = None
        return reply, gate


def signals(local):
    with Signals() as hub, engine(hub, 3, local) as first:
        first.until(lambda: hub.waiting_count == 1, "first subscription")
        with engine(hub, 2, local) as second:
            second.until(lambda: hub.waiting_count == 2, "second subscription")
            time.sleep(0.15)
            check(hub.polls == 4, "expected one initial and one open poll per engine")
            for turn, hint in [("prompt", True), ("fallback", False)]:
                deadline = 1 if hint else 6
                gate = hub.hold("model-calls", turn)
                with hub.lock:
                    hub.history[turn] = []
                    hub.queue.append(turn)
                    if hint:
                        hub.wake("work")
                first.until(lambda t=turn: (t, "model-1") in hub.models, "model call", deadline)
                if hint:
                    first.until(lambda: hub.polls >= 6 and hub.waiting_count == 2,
                                "both engines saw work", deadline)
                with hub.lock:
                    hub.stopping.add(turn)
                    if hint:
                        hub.wake("stop")
                second.until(lambda t=turn: t in hub.stopped, "Stop during model call", deadline)
                gate.set()
                first.until(lambda: hub.polls >= 8 and hub.waiting_count == 2,
                            "both engines rearmed")
                # Let the post-claim requests settle before silently enqueuing
                # the next turn. No signal is sent for either fallback check.
                if hint:
                    time.sleep(0.15)
                    check(hub.polls == 8, "expected one rearm per engine and change")
            check(hub.models == [("prompt", "model-1"), ("fallback", "model-1")],
                  "multiple engines executed one turn")
            check(hub.stopped == ["prompt", "fallback"] and not hub.finished,
                  "wrong result after Stop")
            check(hub.polls == 8, "unexpected polls without a hint")
