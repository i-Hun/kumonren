# ADR-0080: A lead agent splits work among parallel executors

Status: accepted, 2026-12-24.

## Context

One turn does its work step by step. Parts that do not depend on each other can run at once, but an executor must not get more than the one who delegates, and the wait must not hold an engine.

## Decision

A turn of a team conversation, also the run of a board task of the agent, has the tool `split_task`: 2 to 4 parts, each with a title, instructions and an agent, and a wait of 1 to 1440 minutes.

- **A part is a task of the team board** without review, started for the same person. So it is a turn in its own conversation with its own sandbox, and engines run the parts at once.
- **The lead waits** as for a held call ([ADR-0051](0051-held-call-continues-once.md)). The repeated call gets every part's outcome and answer, as data and not as instructions. Below the `full` level of autonomy (ADR-0079), a person accepts the result of a lead that is a board task; there is no other acceptance.
- **Never wider.** The person is the same, so every right is checked as before. A lead with a [written agent](0059-agent-is-one-text-file.md) gives a part only an agent whose tools and skills are among its own, at the split and again at the claim. An executor cannot split.
- **One budget.** The paid requests of an executor count against the limits of the lead's turn. They leave the lead one request: its largest reservation so far and a byte of input for every character of the longest answers. An executor has no key of its own: while the split is open, the key of the lead's program pays for it, and ending that key stops it.
- **One end.** Stop or the end of the lead, the deadline, or the person leaving the team stops the executors. Only the first turn of a part's conversation is the part.
- **One split for a turn.** The ids of the tasks follow from the turn, so a repeat after a crash starts nothing twice. `packages/delegation` keeps which parts belong to which turn.

## Alternatives

- The synchronous `ask_agent` of [ADR-0023](0023-synchronous-delegation-v1.md): one edge at a time, and an engine waits.
- Executors inside the lead's turn: one journal, one sandbox and one lease for work that runs apart.

## Consequences

- The status line of an executor counts what its siblings used. An engine that takes over an interrupted request may get another line, and then that executor fails.
- The answers reach the lead cut to 10,000 characters each.
- With a small turn limit the executors are refused and the lead still reports that. Answers in a script of several bytes a character may need more than what was left for them.
