# Who checks the result

When you assign a new card to the agent, choose how its result is checked. This is separate from [Autonomy](operator.md#autonomy), which controls what the agent may do without asking.

| Choice | What happens | Settings |
|---|---|---|
| **Nobody** | The card is done when the agent finishes, unless the agent says that it cannot. | None |
| **Automatic check** | The agent works in cycles until a command succeeds or a model finds that the result meets the criterion. | Criterion, command, cycle limit, budget, deadline |
| **Another agent** | A published agent checks the result and its evidence. If the checks fail or the reviewer requests changes, the work returns to the assigned agent. | Verifier, reviewer, named checks, attempt limit, budget, deadline, a file or a pull request |
| **A person** | A person accepts the result or sends it back. | Optional required evidence on team boards |

The form explains why an option is unavailable. The card shows who checks it and what is still missing. In the API, set `check` when creating the card. `GET /api/v1/board/checks` and `GET /api/v1/teams/{team}/board/checks` list the available choices; the returned card has a `check` field with its review status.

## When the agent cannot finish

The agent that does a card can call `card_blocked` with a reason. When its turn ends, the card is blocked with that reason, no check runs and cards that wait for it do not start. A final answer without the call counts as a finished card.

If you started a team card, your linked chat can notify you when it needs human review or is blocked and needs attention.

## When the money runs out

When a spending limit of a person, a team, a key or the installation is reached, the card and its check wait and hold no money. They go on by themselves on the next UTC day or month, or as soon as a limit is raised. The card says so and shows when it looks next. You can stop or cancel it meanwhile. A part of a split is ended instead, and its lead decides.

The budget and the deadline of the card itself do not come back. If one of them, or the limit of a single turn, leaves finished work without its check, a person accepts the result or sends it back. Unfinished work is blocked.

## Without a choice

The installation's `KUMONREN_AUTONOMY` determines the default. A person's choice of **Limited**, **Full** or **Yolo** does not change it.

| `KUMONREN_AUTONOMY` | Default | Unavailable on any board |
|---|---|---|
| `full`, `critical` | Nobody | None |
| `reversible`, `read` | A person | Nobody, Another agent |

On a personal board, **A person** cannot require evidence, and **Another agent** supports a reviewer but not a verifier. An **Automatic check** works there too: the card keeps its files between cycles, so `make test` can run until it passes. At `reversible` or `read`, a person must accept a result even after it passes an automatic check.

A [limit of the team or the card](agent-limits.md) works like the same installation level, also for cards already queued or running. Reviewing agents still check their cards; a person then accepts the result. A result handed to a person stays theirs after the limit is removed.

You can choose **A person** at any installation autonomy level. The choice stays with the card if you reassign it and then give it back to the agent. On a team board you can require evidence even at `full`.

## Older API requests

The existing markers and `plan` still work. Do not send `check` together with a marker or `plan` in the same request.

| Board | Existing request | Corresponding choice |
|---|---|---|
| Either | No marker or `plan` | The default |
| Either | `plan` with a goal | Automatic check |
| Team | `[evidence-required]` | A person, with evidence |
| Team | `[agent-review]` with `reviewer` | Another agent: reviewer |
| Team | `[agent-review]` with `work_class` set to `result` | Another agent: verifier |
| Team | `[agent-review]` with `work_class` set to `change` | Another agent: verifier and reviewer, with a pull request |
| Personal | `[agent-review]` with `reviewer` | Another agent: reviewer |
| Personal | `[agent-review]` with `reviewer` and `artifact` | Another agent: reviewer, with a file to deliver |

The older `[evidence-required]` marker requires `reversible` or `read` installation autonomy. Use the explicit **A person** choice to require evidence at `full`.

## Combine checks

To combine an automatic check with a human or agent review on a team card, choose **A person** or **Another agent** when creating it. Then configure the automatic check under **Plan** on the card before it starts. You can still [open a pull request from a personal card](task-change.md#let-a-card-open-its-own-pull-request) using the API marker, or [have an operator pin a change](task-change.md#prepare-the-branch-and-access) as a separate step.

Cards the agent adds or a program imports follow the default. Ask your agent in chat to keep going until a command passes or a condition holds, and it gives the card an automatic check. For projects the agent makes, the result check applies to the project rather than each part. Under **Autonomy**, **Results in review** can let your personal agent accept waiting results from its conversations. It cannot accept a card for which you explicitly chose **A person**.
