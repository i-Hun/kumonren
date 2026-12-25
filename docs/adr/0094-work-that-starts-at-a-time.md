# ADR-0094: Work that starts at a time or on an event

Status: proposed 2026-12-25, together with its code. Builds on [ADR-0022](0022-background-start-check-and-revocation.md) and [ADR-0054](0054-rights-of-a-person.md). Part of [#135](https://github.com/i-Hun/kumonren/issues/135).

## Context
A report every morning or an answer to each alarm: nobody is there to send the message.

## Decision
1. **A trigger is a prompt and what starts it:** one instant, a cron expression with an IANA zone, or an event of another program. It belongs to the person who made it, for their own agent or that of a team of theirs.
2. **A run is an ordinary message of that person.** It goes into a new conversation, or into one that the trigger names. A working conversation hears it as a correction of its turn; otherwise it opens the next turn. A named conversation that is not there is an error, never a new one.
3. **A trigger gives no right.** Before every run the hub asks whether the person may start work without a browser ([ADR-0022](0022-background-start-check-and-revocation.md)), whether they are still in the team and whether the conversation is theirs. Budgets and confirmations are those of any message of theirs. A disabled person's trigger is paused.
4. **A run happens once.** The pass that finds a trigger due locks it, adds the run with the wall time as its key and sets the next time, in one transaction. The message of a run has one request key, so hubs that repeat a send store one message.
5. **What was missed runs once.** After a time without a hub a trigger starts one run, then goes on from now. A run that cannot be sent for six hours, because the sign-in service gives no answer, is given up.
6. **The clock of the zone decides.** A time that the clock skips starts when the clock has jumped over it, and a time that comes twice starts once. PostgreSQL knows the zones.
7. **A restore pauses every trigger**, because one may have been removed since the backup.

## Events
A program sends `POST /hooks/{id}` with up to 100,000 bytes of text. Each trigger has its own secret, derived from `KUMONREN_WEBHOOK_SECRET` and shown once; without that setting there are no events. The trigger says how the program shows it:

| `check` | The program sends |
|---|---|
| `standard` | The headers of Standard Webhooks, not older than five minutes |
| `signed` | The HMAC-SHA256 of the body in hex in a named header, with or without `sha256=` |
| `token` | The secret itself in a named header |

An event is taken once. `standard` names it by its `webhook-id`; the others by the digest of the body, because nothing else is proved, so two equal bodies within 30 days are one event. The body goes into the message after the prompt, marked as data: it gives no right. At most 100 events of one trigger wait; then the answer is 429.

## Scripts
A trigger may carry a command. The engine runs it in the sandbox of the turn before the model, for at most five minutes. If it ends with 0, its output is the answer and no model is called; otherwise, or if it cannot run, the model reads what it printed after the prompt. So an agent wakes only for a difference, and a quiet run costs nothing. It may run again when an engine dies during it, so it should only look. A message that a working turn takes in is not run first: that agent sees the command in the message.

## Parts
`packages/triggers` keeps triggers and runs, and `hub/trigger_loop` sends the messages every two seconds. A person has at most 100 that can still start. Runs are kept for 30 days.


A day of the month and a day of the week in an expression must both match. Oban, which the queue brings, reads it. The API is `/api/v1/triggers` ([description](../openapi.json)).

## Not yet
The page in the web UI waits for its redesign (#381). The agent has no tool to make a trigger.

## Alternatives
- **Cron of Oban:** schedules would live in Elixir ([ADR-0044](0044-gleam-core-elixir-packages.md)).
- **A job for each next time.** A change would have to find and remove it.
- **A turn of its own kind.** A message already has rights, budgets, history and Stop.
- **The hub runs the script:** a second path to the sandbox.
- **A check for each known service:** three settings cover them.
- **Stored secrets:** a copy of the database could start work.
