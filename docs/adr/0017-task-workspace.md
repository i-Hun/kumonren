# ADR-0017: Agent exchange and separate Planner as a hub module

Status: proposed 2026-12-20. Comparison: [references.md](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/references.md).

## Context
People and agents need one board with tasks, assignment, review and responsibility, like Multica, whose licence (Apache-2.0 plus conditions on hosting, embedding and branding) cannot be passed on.

## Decision
- A **task module in the hub**, Apache-2.0, on hub identity, `Authorizer`, audit, queue, scheduler. Multica is an idea only: no code, UI resource or asset copied ([§3.5](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/03-components.md#35-licence-policy-and-supply-chain)).
- [§7.6](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/07-team-agents-and-tasks.md#76-task-workspace-board) owns schema and transitions. A addresses B; B plans privately in [Planner](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/19-workspace.md), returns only the permitted result. Humans may submit without an agent. Only a personal agent's owner accepts its assignment; neither assignment nor acceptance launches work. Not [synchronous delegation](0023-synchronous-delegation-v1.md), not a Planner replica.
- Agents: `tasks` MCP server; people: web UI and messengers.
- External trackers via MCP adapter in v1.5; no mirroring in v1.

## Consequences
- Board screens in the web UI ([ADR-0036](0036-web-ui-vue-nuxt-pinia.md)); squads and custom workflows later.
- Customers may run Multica beside Kumonren; never bundled.