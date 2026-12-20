# ADR-0017: Agent exchange and separate Planner as a hub module

Status: proposed (20 December 2026). Comparison: [references.md](../references.md#2-agent-platforms-registries-and-building-blocks).

## Context
The project owner wants a team and process level that puts people and agents
of any kind on one board: tasks, assignment, statuses, review, responsibility,
like Multica. Multica v0.17.0 (Go, Next.js, PostgreSQL) has issues whose
assignee is a member, an agent or a squad, runs, review, autopilots, skills and
an MCP server. Its licence is Apache-2.0 with extra conditions: no hosting for
third parties and no embedding in a distributed product without a commercial
licence, the Multica name and logo must stay in any derived UI, and the terms
may tighten in later versions. It signs in by e-mail code or Google only (no
OIDC), sends daily telemetry by default, and runs agents as unsandboxed CLI
processes on connected machines.

## Decision
- A **task module in the hub**, Apache-2.0, ideas from Multica, no code or UI
  from it. Place: between the control plane and execution; it uses the hub's
  identity, `Authorizer`, audit, queue and scheduler, and a task links to agent
  turns and compute jobs.
- Data model: `board(scope: team)`, `task(status, category,
  created_by, assignee, accountable_owner, parent, external_ref)`,
  `task_relation(blocks | relates)`, `task_run(agent, turn or job, status incl.
  pending_approval and pending_job, cost)`, `review(requested_from, state)`,
  `task_event` (append-only), `task_trigger(cron | webhook)`.
- Rules: an assignee may be a user, a personal, service or team agent; the
  accountable owner is always a human; when the last run came from an agent,
  `done` needs an approved review by a human the `Authorizer` allows; actions
  `task.create`, `task.assign`, `task.review`, `task.run`.
- A assigns B a subtask, B clarifies in-thread and returns a scoped result to A (§7.6).
  The separate Hermes-style Planner (§19) owns private steps, not a board filter or replica.
  Neither authority nor launch follows an assignment. Humans may join the exchange.
- Agents use the board through a hub MCP server (`tasks`), people through the
  web UI and messengers.
- Statuses: `backlog, todo, in_progress, blocked, in_review, done, cancelled`;
  no custom statuses in v1.
- v1.5: adapter that mirrors a task to an existing tracker (Jira, GitLab
  issues, Plane) over MCP, for companies that keep their tracker.

## Rejected
- Multica bundled in the Kumoren chart: its conditions would pass to every
  Kumoren user (a service provider running Kumoren for clients would need
  Multica's permission), plus a second user store without OIDC and default
  telemetry. A customer may still run Multica for itself next to Kumoren.
- Fork of Multica: inherits the same conditions; Go and Next.js beside Gleam.
- Only an external tracker: approvals, agent checkpoints and the
  `Authorizer` would live outside the platform.
- [Orca](https://orca.dev/): rejected only for the Team board; primary UX reference for [Kumoren Workspace](../spec/19-workspace.md).

## Consequences
- About six tables and a board screen in `kumoren-ui` ([ADR-0036](0036-web-ui-vue-nuxt-pinia.md)); squads (an agent routing work to
  agents) and custom workflows later.
