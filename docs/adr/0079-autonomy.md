# ADR-0079: Agents are fully autonomous unless a company says less

Status: accepted 2026-12-25. The owner decided that every level of autonomy is a setting and that the highest is the default. Changes when a person is asked in [ADR-0034](0034-approval-card-and-scopes.md), [ADR-0051](0051-held-call-continues-once.md), [ADR-0061](0061-web-search.md) and [ADR-0070](0070-plan-with-checks.md), and replaces the approval for external writes of item 8 in [ADR-0019](0019-review-items-and-v1-guards.md), which was never built.

## Context
The catalog marks each tool with `allow`, `ask` or `ask_alone`, and an agent stopped at each of the last two. `send` always stopped. On the board of a team a person had to accept each result of an agent before the next task could start. No setting could change that.

## Decision
1. **One setting, `KUMONREN_AUTONOMY`** (`hub.autonomy` in the chart), for all agents of the installation:

| Level | A person is asked about | A task of the agent on a team's board ends |
|---|---|---|
| `full`, the default | nothing | with its turn |
| `reversible` | tools marked `ask_alone`, and `send`: what cannot be taken back | when a person accepts it |
| `read` | tools marked `ask` too. This is how it was before | when a person accepts it |

2. **The marks stay in the catalog and say what a tool does.** The level says from which mark on a person is asked. To have a single tool confirmed, choose `reversible` and mark that tool alone with `ask_alone`.
3. **Only whoever runs the installation changes the level.** It is not in the database, in an API or in a tool, so neither a person in a chat, a model nor a page can raise it. A word that is not a level stops the hub at its start.
4. **A call without a question is the free call that existed already:** written down first, sent at most once, never repeated after an unknown outcome.
5. **A question that was asked is decided by its person,** also when the level has gone up since. When it went down, a call that the gateway asks about gets a no without a yes. A task keeps the rule that held when it was given to the agent.

## What stays the same at every level
Nobody is asked about these. They refuse, or a person starts them:

- **Rights and accounts:** an agent does only what its person may do, with the account that this person connected. An agent that people wrote has only the tools that it names.
- **Money and time:** budgets, limits, Stop.
- **Network:** a sandbox reaches only the hosts of the operator ([ADR-0050](0050-sandbox-egress.md)).
- **Addresses:** without a yes a reading tool opens only an address that a person wrote or its server showed ([ADR-0061](0061-web-search.md)). At `full` this holds for tools marked `ask` too.
- **Questions of the agent** ([ADR-0062](0062-question-with-a-default.md)): it asks when it needs to know something, and goes on with its default.

## What the action log keeps
For each call that nobody was asked about: the person for whom, the tool, the turn, the level, when it started and how it ended. The arguments and the answer are in the journal of the turn.

## Alternatives
- **Only publish tools with `allow`.** No setting. But then the catalog no longer says what destroys, and a company that wants questions marks hundreds of tools again.
- **A level for each team, agent or person.** More to look at. It can come as a lower level under this one.
- **Keep the questions where an installation is upgraded.** Nobody could say later why two of them differ. No release has these questions yet.

## Consequences
- At `full` an agent deletes and sends for its person without asking. Nothing takes that back.
- At `full` a bad result ends its task too. It cannot be sent back: a new task corrects it.
- **A page or a mail can mislead an agent,** and at `full` no person stands between that and a change. What limits the harm is above: rights, tools, addresses, budgets. An agent that reads what strangers write and can write outside is the case for `reversible`.
- An upgraded installation without the setting asks no more. To keep the questions, set `read` before the upgrade.
- A copy of the hub with a lower level refuses calls of one with a higher level while both run. The agent hears that nothing was sent.
