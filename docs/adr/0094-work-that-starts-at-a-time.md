# ADR-0094: Work that starts at a time

Status: proposed 2026-12-25, together with its code. Builds on [ADR-0022](0022-background-start-check-and-revocation.md) and [ADR-0054](0054-rights-of-a-person.md). Part of [#135](https://github.com/i-Hun/kumonren/issues/135).

## Context
A person wants a report every morning, one job tonight, or a running conversation reminded on Friday. Nobody is there to send the message.

## Decision
1. **A trigger is a prompt and a time.** The time is one instant, or a cron expression with an IANA zone. It belongs to the person who made it, for their own agent or that of a team of theirs.
2. **A run is an ordinary message of that person.** It goes into a new conversation, or into one that the trigger names. A working conversation hears it as a correction of its turn; otherwise it opens the next turn. A named conversation that is not there is an error, never a new one.
3. **A trigger gives no right.** Before every run the hub asks whether the person may start work without a browser ([ADR-0022](0022-background-start-check-and-revocation.md)), whether they are still in the team and whether the conversation is theirs. Budgets and confirmations are those of any message of theirs. A disabled person's trigger is paused.
4. **A run happens once.** The pass that finds a trigger due locks it, adds the run with the wall time as its key and sets the next time, in one transaction. The message of a run has one request key, so hubs that repeat a send store one message.
5. **What was missed runs once.** After a time without a hub a trigger starts one run, then goes on from now. A run that cannot be sent for six hours, because the sign-in service gives no answer, is given up.
6. **The clock of the zone decides.** A time that the clock skips starts when the clock has jumped over it, and a time that comes twice starts once. PostgreSQL knows the zones.
7. **A restore pauses every trigger**, because one may have been removed since the backup.

`packages/triggers` keeps triggers and runs, and `hub/trigger_loop` sends the messages every two seconds. A person has at most 100 that can still start. Runs are kept for 30 days.

```sh
curl https://kumonren.example/api/v1/triggers \
  -H "authorization: Bearer $KUMONREN_TOKEN" \
  -H "content-type: application/json" \
  -d '{"name": "Orders", "prompt": "Which orders are late?",
       "cron": "0 8 * * MON-FRI", "zone": "Europe/Berlin"}'
```

A day of the month and a day of the week that are both given must both match. The expressions are read by Oban, which the queue already brings.

## Not yet
In the next changes of #135: an event of another program as a second kind of trigger, a script that runs without a model and wakes the agent only on a difference, and the page in the web UI. The agent has no tool to make a trigger.

## Alternatives
- **Cron of Oban.** One leader asks, and the schedules would live in Elixir ([ADR-0044](0044-gleam-core-elixir-packages.md)).
- **A job of the queue for each next time.** A change or a pause would have to find and remove it; a row with the next time is changed in place.
- **A turn of its own kind.** The message of a person already has rights, budgets, history, Stop and notifications.
