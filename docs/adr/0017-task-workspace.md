# ADR-0017: Agent exchange and separate Planner as a hub module

Status: proposed (20 December 2026). Comparison: [references.md](../references.md).

## Context
The owner wants people and agents on one board with tasks, assignment, review and responsibility, like Multica. Multica's licence (Apache-2.0 plus conditions on hosting, embedding and branding) cannot be passed on.

## Decision
- A **task module in the hub**, Apache-2.0. Multica is an idea only: no code, UI resource or asset is copied ([§3.5](../spec/03-components.md#35-licence-policy-and-supply-chain)). It uses hub identity, `Authorizer`, audit, queue and scheduler.
- [§7.6](../spec/07-team-agents-and-tasks.md#76-task-workspace-board) owns schema and transitions. A addresses B; B plans privately in [Planner](../spec/19-workspace.md) and returns only the permitted result. Humans may submit without an agent. Only a personal agent's owner accepts its assignment; neither assignment nor acceptance launches work. Not [synchronous delegation](0023-synchronous-delegation-v1.md), not a Planner replica.
- Agents use the `tasks` MCP server; people use the web UI and messengers.
- External trackers via MCP adapter later (v1.5); no mirroring in v1.

## Consequences
- Board screens in `kumoren-ui` ([ADR-0036](0036-web-ui-vue-nuxt-pinia.md)); squads and custom workflows later.
- A customer may run Multica itself beside Kumoren; it is never bundled.
