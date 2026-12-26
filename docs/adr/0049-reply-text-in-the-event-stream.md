# ADR-0049: The text of an answer comes in the event stream of the turn

Status: accepted 2026-12-22.

## Context
`GET /api/v1/turns/{id}/events` sends the journal of a turn as server-sent
events and resumes after a gap by `Last-Event-ID`, the number of an event. The
journal holds numbers, codes and digests, never a text, and is never changed. A
person who waits for the personal agent wants to read its answer while the model
writes it.

## Decision
**One number.** Each part of the text is an ordinary event `reply.text` of the
journal with the facts `request_id` and `text_part`. The number of the event
stays the only `Last-Event-ID`. Order, and that nothing follows the final event,
come from the journal as before.

**The text is in `history.text_part`**, a temporary copy for the person who
watches. A part never changes but may be deleted. The stream adds the text to
the event when it sends it, or `null` if the part is gone.

**One transaction writes a part**: hold the claim, store the text, record the
event. So after Stop, after a lost claim and after the end of the turn nothing
is written.

**The hub asks the provider for a stream** only when the engine sets `show_text`
and the agent of the turn is `personal`. The engine sets it for the requests of
an answer, not for a summary. The first text is stored at once, more of it at
most twice a second, and the rest before the answer is saved. Retries stay as
they were: a reply that breaks off may be paid, so it is lost and not repeated.
A text that cannot be stored stops the show, not the answer.

**The comparison agent is never shown.** Its reply holds a private draft and
citations that the hub has not checked yet. The text of a model other than the
allowed one is not shown either: its answer fails the turn
([ADR-0030](0030-model-endpoints-gateway-no-default.md)).

## What a client does
- Join the parts with the same `request_id`. A new `request_id` starts a new
  text: the model was asked again, after a refusal or after its tools ran.
- The answer of the turn is the text of the last `request_id` before
  `turn.done`.
- The answer that the session stores is the one that counts. The view may lack
  the end of it if a part could not be written; then show the stored answer. A
  text of `null` means the same.

## Rejected
- *The text in the journal.* The journal cannot be changed and must stay without
  texts, or nothing in it could ever be deleted.
- *A composite `Last-Event-ID`* of an event and a position in a text. Two
  sequences would have to agree about order and end, and every client would have
  to know about both.
- *Only memory or pub/sub.* A restart of the hub or a reader on another hub
  would lose the text, and resuming would need a second way.
- *Reading the saved model answer.* It appears only when the model has finished.

## Consequences
- What was written before Stop stays visible to a reader, though the turn has no
  answer.
- Deleting a turn must delete its parts too. They may also be deleted earlier,
  once the turn has ended.
- An answer costs up to two small transactions a second while the model writes,
  and each hub asks the journal twice a second for all its open streams at once.
  Only a stream whose turn has something new reads.
- A silent stream asks for the session of its reader every 10 s, and every page
  still asks before it goes out.
- A provider or gateway that ignores the request for a stream and sends one JSON
  still works: the text then comes as one part.
- A gateway must pass `stream_options`, or the reply has no token counts and the
  maximum stays counted for it.
