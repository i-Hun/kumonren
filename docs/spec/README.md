# Kumoren specification

Draft, 20 December 2026; nothing implemented. Personal AI agent with memory per employee, shared team agents, on company infrastructure; **fully open source** (Apache-2.0, [ADR-0021](../adr/0021-fully-open-source.md)). Hub and Kumoren Engine: Gleam on BEAM/OTP from v1; Hermes is a functional reference only. ~1,000 users per Kubernetes installation; same code on one machine for pilots. Design: [Architecture](../architecture.md); decisions: [ADRs](../adr/README.md); owning chapters specify contracts.

## Read by scenario

Start at [Atlas comparison and build order](16-acceptance-and-release.md#1621-build-order-compare-two-atlas-runs). Session → 2, 5, 6, 4; scheduled work → 19, 7, 17; memory → 8, 9; jobs → 10, 11, 14; adapter replacement → [ADR-0038](../adr/0038-module-contracts.md), 3, 18; install → 12, 13, 15; verify → 16.

[Upstream checks](upstream-boundaries.md), [Gleam probe](gleam-probe.md), [Oban probe](oban-probe.md), [historical Hermes probe](hermes-probe.md): named versions only, not release evidence. Acceptance tests are obligations, not results. Memory review trigger: ≥ 20 % of personal turns restricted by protected context → reopen the design, never relax source checks ([§8.4.3](08-memory-and-knowledge.md#843-context-tag-set-and-protected-context), [ADR-0019 §9](../adr/0019-review-items-and-v1-guards.md#9-stateless-chat-pod-only-for-code-rejected)).

## Chapters

1. [Purpose, glossary and v1 boundaries](01-scope.md)
2. [Roles, user journeys and recovery](02-roles-and-journeys.md)
3. [Components, provenance, licences, versions](03-components.md)
4. [Planes and contracts](04-planes-and-contracts.md)
5. [Identity and security](05-identity-and-security.md)
6. [Kumoren Engine lifecycle](06-hermes-lifecycle.md)
7. [Team agents, delegation and tasks](07-team-agents-and-tasks.md)
8. [Memory and knowledge](08-memory-and-knowledge.md)
9. [Registry, skills and MCP](09-registry-skills-mcp.md)
10. [Models and compute](10-models-and-compute.md)
11. [Company infrastructure](11-company-infrastructure.md)
12. [Installation](12-installation.md)
13. [Operations and recovery](13-operations-and-recovery.md)
14. [Performance and quality](14-performance-and-quality.md)
15. [Pilot and rollout](15-pilot-and-rollout.md)
16. [Acceptance and release](16-acceptance-and-release.md)
17. [Web UI (`kumoren-ui`)](17-web-ui.md)
18. [Repositories and release boundaries](18-repositories.md)
19. [Workspace, Planner and Schedules](19-workspace.md)

Screens: [mockups/](mockups/); diagrams: [diagrams/](diagrams/).
