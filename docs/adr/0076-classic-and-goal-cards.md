# ADR-0076: Classic and Goal cards

Status: accepted, 2026-12-24.

## Context

A card of the agent is one turn. Some work is done only when a result can be checked, and the agent that did the work is not the one to say so (#134).

## Decision

A card runs `classic` (default) or `goal`. Classic is one turn with any number of steps within budget, without a judge. A goal has a criterion, a check, a cycle limit (default 20, at most 100) and may have a budget and a deadline. Either mode may have a deferred start: the hub starts it as the member who scheduled it, if that member may still start it. A change of the plan removes the schedule, so nobody pays for a plan they did not schedule. A start that did not finish, also one that claimed the card and sent nothing, is repeated: it keeps a note and waits behind the others.

One attempt is one claim and one conversation. Each further cycle is a message of the hub into it, with a request key from the attempt and the cycle. `hub/team_board/goal_loop` runs this outside the HTTP path; every step is safe to repeat and to run in several hubs. A message of a cycle that a turn of the starter took in as a correction has no turn of its own: once no turn works, the hub sends it again.

### The check

- With a command, the claim of the turn names it. The engine runs it in the sandbox of the turn after the model loop, outside the model, and `finish` brings exit code and output. Exit code 0 passes.
- Without a command, one model call without any tool judges the result, which it gets as data. It answers strictly `{"met": bool, "gaps": string}`. It is paid by the budgets of the person and their teams, and its saved answer makes a repeat free.

Only `passed` finishes the work. Whether a person must accept it follows the [autonomy rule at assignment](0079-autonomy.md). An unreadable or failed judge and a missing command result are not success.

### When the loop stops

The card is blocked with a note that starts with `goal:`: the cycle limit; the budget (settled and held cost of the turns of the attempt and of its judges); the deadline; no progress; an unreadable or failed judge; a missing check. Budget and deadline also stop a turn that works: it is stopped first and the card is blocked then. A stopped turn of a goal past its limits blocks the card, also when a person pressed Stop.

No progress is fixed here, before it is used:

- with a command: exit code and output are identical in 3 consecutive cycles;
- with a judge: the result of the executor is identical to that of the previous cycle.

A turn that runs or waits for a person gets no message and no retry. A failed turn blocks and a stopped one releases, as for any card. Stop or cancel between cycles releases or cancels the card. Unblock and start begin a new attempt: the count of cycles and the budget of the card start again. An agent has no route to the board, so it defers nothing itself.

## Alternatives

- The loop inside one turn of the engine: the executor would see and could steer its own check.
- A check by the advisor model (#132): it advises the executor and is not independent of it.
- A sandbox call of the hub for the command: a second path to the sandbox. The engine already has one.

## Consequences

- An engine without this change brings no result, so a command goal is blocked, never passed.
- The command sees files that the agent wrote: it checks the work, not an adversary.
- The web UI shows and sets plans on the board of a team.
