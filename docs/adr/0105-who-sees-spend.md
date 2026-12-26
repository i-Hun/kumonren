# ADR-0105: Who sees spend and who sets limits

Status: proposed 2026-12-26, together with its code. Needed by [#300](https://github.com/i-Hun/kumonren/issues/300).

## Context
Limits of people and teams work, but only the operator saw spend and set them, with commands. [ADR-0054](0054-rights-of-a-person.md) gives roles; it says nothing about money.

## Decision
- **Everybody reads their own spend** by model, day and conversation.
- **A lead reads what counts for their team** by person, model and day. That is every request of each member, because a request counts for every team of its person. Their conversations stay theirs: no title of one is shown.
- **An administrator reads the spend of the company** by person, team, model and day, and that of every team. It names no conversation.
- **Only an administrator sets or removes a limit** of a person or a team. A lead who could raise the limit of their team could spend past what the company allowed it.
- **The owner of a limit is warned** from 80 percent of it: the person for their own, every member for a team, an administrator for the budget of the installation. A warning names no amount, so a member does not learn what their team spent.
- **Reading what is not only one's own, and every change of a limit, is in the action log.**

## Alternatives
- **A lead lowers the limit of their team.** Useful, but two rules for one button; an administrator does it today.
- **A warning by chat or mail.** It needs a job and a record of what was sent. The web page and the menu show it where the person works.
- **A count kept for each account.** Faster to read and a second truth beside the reservations, which the limits are summed from.

## Consequences
- A report sums the reservations of the whole period each time it is asked, and the menu asks for the warnings on every page. With much history this needs totals that are kept.
- A person who reaches the hub only through chat or a program is not warned.
- Limits still cover everything since the installation began.
