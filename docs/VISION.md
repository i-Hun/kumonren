# Vision

Kumonren is an agent harness that a company runs itself. The model is free inside a sandbox. Rights, money and actions outside the sandbox are checked by the hub.

## For whom

- **Employee:** a personal agent that remembers, works in chat and does what it was asked on its own. A company sets [what it asks about first](adr/0079-autonomy.md).
- **Team:** a shared agent and a board where people and agents take tasks.
- **Operator:** one installation, clear limits, costs by person and team, an audit trail, tested recovery.

The first users are one team of about ten people. The target is a company of about a thousand.

## What is inside

| Part | What it does |
|---|---|
| Agent loop | Calls the model, runs tools in a sandbox, manages context |
| Sandbox | Runs commands without keys and without direct network access |
| MCP Hub | Catalogue of tools, their keys and the decision who may call them |
| Skill Hub | Skills with versions, a check before installation, access by team |
| Agent board | The private plan of one agent |
| Team board | Tasks between people and agents, with human review |
| Memory | Personal and team memory with access rules |
| Control | Sign-in, approvals, budgets, audit |

## Where it runs

Kubernetes is the main target. One computer with plain Docker runs the same images, schema and API. Only the driver that starts sandboxes differs.

## Principles

1. **A Gleam core.** The compiler sees all of our logic. Ready packages may be in Elixir or Erlang.
2. **PostgreSQL holds the state.** Any process may die at any moment.
3. **The hub decides, the agent proposes.** A model never grants itself rights or budget.
4. **No hidden choices:** no default model, no silent fallback, no automatic sharing of memory.
5. **Ready parts first.** We write the harness and its control, not protocols and databases.
6. **Short documents.** What the code or a schema already says is not repeated.

## What we do not do

- A second agent loop or an adapter for someone else's agent.
- A paid edition, a licence key or telemetry.
- Before the pilot: standby hubs, offline delivery, heavy compute jobs, an organisation-wide knowledge layer.
