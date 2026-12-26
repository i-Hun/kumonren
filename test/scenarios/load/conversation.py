"""Compare one JSON snapshot with what this reader knows, including the earlier turns."""

import hashlib
import json

from company import TURNS_OF_SESSION
from judge import ANSWERS, ONE_TURN
from record import PRIVATE


def answer_of(turn):
    # The API carries the checked answer (including any citations) as JSON text.
    return json.loads(turn["answer"])["text"] if turn["state"] == "done" else None


def snapshot(record, answer, name, history, accepted, ended):
    """A scheduled page can race a send or a finish. Require everything known when the
    read started, allow a longer prefix only if those questions have actually been sent."""
    text = answer.text
    body = json.loads(text)
    record.scan(text, history[-1].earlier if history else set(), name)
    if body["session_id"] != name:
        record.broken(PRIVATE, f"{name} shows the conversation {body['session_id']}")
        return None
    messages = body["messages"]
    if history is None:
        check_old(record, name, messages)
        return None
    if not accepted <= len(messages) <= len(history):
        record.broken(ONE_TURN, f"{name}: {len(messages)} messages for {accepted} accepted")
        return None
    ids = set()
    for expected, message in zip(history, messages):
        turn = message["turn"]
        if (message["sequence"] != expected.sequence or message["text"] != expected.question
                or message["correction_read"] is not None or not turn or not turn["turn_id"]
                or turn["turn_id"] in ids or expected.turn_id not in (None, turn["turn_id"])):
            record.broken(ONE_TURN, f"{name}: wrong message or turn at {expected.sequence}")
            return None
        ids.add(turn["turn_id"])
        expected.turn_id = turn["turn_id"]
        if expected.sequence <= ended and (
                turn["state"] != expected.state or answer_of(turn) != expected.answer):
            record.broken(ANSWERS, f"{name}: the result of {expected.marker} changed")
    return messages[-1]["turn"]


def check_old(record, name, messages):
    """The seeded answers have no markers. Their turn ids still identify the owner."""
    number = name.removeprefix("old-")
    if len(messages) != TURNS_OF_SESSION:
        record.broken(ONE_TURN, f"{name}: {len(messages)} old questions")
    for at, message in enumerate(messages, 1):
        turn = message["turn"]
        wanted = hashlib.md5(f"old-turn-{number}-{at}".encode()).hexdigest()
        if not turn or turn["turn_id"] != wanted:
            record.broken(PRIVATE, f"{name}: wrong old turn at {at}")
        elif (message["sequence"], message["text"], answer_of(turn)) != (
                at, f"An old question {at}.", "An old answer."):
            record.broken(ANSWERS, f"{name}: changed old exchange at {at}")
