# ADR-0095: The list of conversations says who waits and who works

Status: accepted 2026-12-25. Uses [ADR-0057](0057-list-and-removal-of-conversations.md).

## Context
With several conversations at work a person cannot tell from titles and times which one waits for their yes, which still works and what is new. A turn waits for hours, so the one that needs them may be far down the list.

## Decision
1. **Each entry of the list says what its conversation does:** waits for the person, works, failed or idle, taken from the running turn, else from the latest one. With it come the step, the cost so far, the chosen agent and whether there is news.
2. **Waiting means the person has to answer:** the turn waits and has an open approval or question. A turn that waits for a timer or a delegation works.
3. **The first page also carries those with a running turn,** at most 100, whatever their time.
4. **News is one mark on the session.** It is the id of the turn that ended, of the approval or of the question. Reading the conversation stores the mark of exactly what it returns. The upgrade marks ended turns as seen.
5. **A fixed number of queries a page.** Each module that owns a fact reads it for a list of ids, and the hub joins them for the ids that are the person's.
6. **The web asks again,** every 3 s while something runs and every 15 s otherwise, while the tab is visible. What the timer asks carries `x-unattended: 1` and does not count against the idle limit of the session (ADR-0022).
7. **The board says that the agent of a task waits for a person,** to every member of the team.

## Alternatives
- **A stream of events for the list.** Faster, with one more long connection and its recovery to keep right.
- **A state kept on the session.** One query, and every module that ends or pauses a turn would have to write it.
- **A seen mark for each person.** A conversation has one person, so it is not needed.

## Consequences
- A change shows after some seconds. Revisit when polling costs too much.
- A conversation beyond the 100 newest running ones is found only by its page.
- A read by a program with a key also marks the news as seen.
