"""A reader of the events of a turn, and what all its readers must have got.

There are 1,500 events a second, so a reader looks only for the time and the end of each,
and the rest is read once when the stream is over."""

import asyncio
import json
import re
import time
from collections import defaultdict
from datetime import datetime

import wire
from record import ABOVE, pause

STREAMS = "each reader of a stream gets every event once and the whole answer"
ENDINGS = "streams end only for a reason"
# The hub ends the stream of a browser when the provider has to confirm its session, which is
# once in 15 minutes: few of the streams, that last some seconds.
MOST_ENDED = 0.1
RETRY_SECONDS = 2
# Neither stands inside of a text: a quote is escaped there.
CREATED = re.compile(r'"created_at": ?"([^"]+)"')
ENDS = re.compile(r'"kind": ?"turn\.(?:done|failed|stopped)"')


async def follow(record, turn, headers, cut=None):
    """Reads to the final event, as an `EventSource` does: after a break it goes on behind the
    last event that it has. `cut` breaks it once after so many events."""
    browser = "cookie" in headers
    record.streams[f"{turn.kind}: people" if browser else "token"] += 1
    ended = False  # By the hub, before the final event.
    path = f"/api/v1/turns/{turn.turn_id}/events"
    events = []  # The id and the text of each.
    tries = 0
    first_opened, resumed = time.time(), False  # After the hub ended it.
    try:
        while True:
            after = {"last-event-id": events[-1][0]} if events else {}
            phase, opened, before = record.phase, time.time(), len(events)
            record.requests[phase] += 1
            try:
                request = {**headers, **after, "accept": "text/event-stream"}
                async with record.hub.stream(path, request) as (status, incoming):
                    if status == 200:
                        async for event in incoming:
                            events.append(event)
                            if found := CREATED.search(event[1]):
                                created = datetime.fromisoformat(found[1]).timestamp()
                                if created > opened:
                                    record.samples[record.phase, "event"].append(
                                        time.time() - created)
                                elif resumed and created > first_opened:
                                    record.samples[
                                        record.phase, "event after a resumed stream"
                                    ].append(time.time() - created)
                            if ENDS.search(event[1]):
                                return events
                            if len(events) == cut:
                                break
                if cut and len(events) == cut:
                    cut = None
                    record.checks["stream cut and resumed"] += 1
                    continue
                if status == 200 and browser:
                    record.checks["stream ended by the hub and resumed"] += 1
                    record.streams[f"{turn.kind}: people, ended by the hub"] += not ended
                    ended = resumed = True
                    # The next request makes the hub ask the provider.
                    await asyncio.sleep(RETRY_SECONDS if incoming.retry is None
                                        else incoming.retry)
                    continue
                if status == 503 and phase in ABOVE:
                    record.refused[phase] += 1
                else:
                    if status == 200:
                        record.broken(ENDINGS, f"{turn.marker}: with the token of the API, "
                                               f"after {len(events)} events")
                    record.fail(phase, f"event stream: {status}", turn.kind,
                                f"ended after {len(events)} events")
            except wire.FAILURES as error:
                record.fail(phase, f"event stream: {type(error).__name__} {error}", turn.kind)
            tries = 1 if len(events) > before else tries + 1
            await pause(tries)
    finally:
        record.scan("\n".join(data for _, data in events), turn.earlier, path)


def compare(record, turn, heard):
    """Every reader got the same journal, and its final reply matches this exact message."""
    record.checks["compared streams"] += len(heard)
    raw = heard[0]
    first = [(number, json.loads(data)) for number, data in raw]
    wrong = lambda text: record.broken(STREAMS, f"{turn.marker}: {text}")
    turn.events = len(raw)
    if not first or first[0][1]["kind"] != "turn.opened" or (
            first[0][1]["facts"]["message_sequence"] != turn.sequence):
        return wrong("the stream does not open with this message")
    if any(event["turn_id"] != turn.turn_id for _, event in first):
        wrong("an event belongs to a different turn")
    if [number for number, _ in raw] != [str(at) for at in range(1, len(raw) + 1)]:
        wrong(f"numbers {[number for number, _ in raw]}")
    if any(number != str(event["sequence"]) for number, event in first):
        wrong("an id is not the number of its event")
    for other in heard[1:]:
        if other != raw and [(number, json.loads(data)) for number, data in other] != first:
            wrong("two readers got different events")
    end = first[-1][1]["kind"]
    if end != f"turn.{turn.state}":
        wrong(f"it ends with {end}, and the turn is {turn.state}")
    # Another engine may have asked again. Text part numbers span the entire turn.
    texts = defaultdict(list)
    part = 0
    for _, event in first:
        if event["kind"] == "reply.text":
            part += 1
            if event["facts"]["text_part"] != part or not event["text"]:
                return wrong(f"missing or invalid text part {part}")
            texts[event["facts"]["request_id"]].append(event["text"])
    if end == "turn.done" and (
            not texts or "".join(next(reversed(texts.values()))) != turn.answer):
        wrong("the text of the stream is not the answer")
