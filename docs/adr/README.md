# Architecture decision records

Short records of key decisions. Format: context, decision, rejected alternatives, consequences.

| ADR | Title |
|---|---|
| [0001](0001-control-plane-and-runtime-boundary.md) | Control plane and agent runtime boundary |
| [0002](0002-language-gleam-on-beam.md) | Gleam on BEAM/OTP for the hub and Kumoren Engine |
| [0003](0003-two-deployment-modes.md) | Two deployment modes from one code base |
| [0004](0004-state-in-postgres.md) | Platform state in PostgreSQL and versioned object storage |
| [0005](0005-access-layer-and-policy-engine.md) | Access layer and policy engine |
| [0006](0006-mcp-hub.md) | MCP hub: agentgateway plus our catalog and vault |
| [0007](0007-model-gateway.md) | Model gateway |
| [0008](0008-code-sandbox.md) | Where code runs: terminal container and compute plane |
| [0009](0009-observability-and-evals.md) | Observability and evals |
| [0010](0010-frontend-lustre.md) | Frontend: Lustre (Gleam), React only as an exit (superseded by 0018, UI now 0036) |
| [0011](0011-install-helm-without-operator.md) | Install: Helm chart and in-hub reconcile, no CRD operator |
| [0012](0012-license-open-core.md) | License and open-core boundary (superseded by 0021) |
| [0013](0013-control-and-compute-planes.md) | Separate control plane and compute plane |
| [0014](0014-agent-runtime-hermes-python.md) | Kumoren Engine — one native Gleam agent loop from v1 |
| [0015](0015-reference-platforms.md) | Architecture template: Coder and JupyterHub, GitLab Runner, Databricks plane split |
| [0016](0016-registry-in-hub-postgres.md) | Registry of skills, MCP servers and agent profiles in the hub, modelled on Nacos |
| [0017](0017-task-workspace.md) | Inter-agent Team board and separate per-agent Planner |
| [0018](0018-hub-and-ui-elixir-liveview.md) | Gleam hub, Wisp/Mist, Oban OSS and one PostgreSQL bridge |
| [0019](0019-review-items-and-v1-guards.md) | External review: v1 scope cuts, guards, stateless chat agent rejected |
| [0020](0020-memory-layer.md) | Replaceable memory and platform Knowledge Layer |
| [0021](0021-fully-open-source.md) | Fully open source: no enterprise edition, no vendor dependencies |
| [0022](0022-background-start-check-and-revocation.md) | Background start check and revocation |
| [0023](0023-synchronous-delegation-v1.md) | Synchronous delegation to team and service agents in v1 |
| [0024](0024-private-team-agent-state-single-steward.md) | Private team-agent state, single steward, derived-data ACL |
| [0025](0025-terminal-file-boundary.md) | Terminal file boundary inside the agent pod |
| [0026](0026-hub-leadership-sessions-epoch.md) | Hub leadership, sessions and epoch-checked mutations |
| [0027](0027-job-checkpoint-join-one-database.md) | Job/checkpoint join, hub and Oban in one database |
| [0028](0028-workspace-snapshots-two-archives.md) | Workspace snapshots — two archives, one manifest, generations |
| [0029](0029-backup-and-restore-topology.md) | Backup and restore topology |
| [0030](0030-model-endpoints-gateway-no-default.md) | Model endpoints, mandatory gateway, no default model |
| [0031](0031-capacity-sizing.md) | Capacity sizing per dimension, then reserve and HA |
| [0032](0032-install-checks-split-oidc-default.md) | Install checks split, OIDC default |
| [0033](0033-pilot-cutover-and-rollback.md) | Pilot cutover and rollback |
| [0034](0034-approval-card-and-scopes.md) | Approval card and scopes |
| [0035](0035-provenance-modes.md) | Provenance modes for every component |
| [0036](0036-web-ui-vue-nuxt-pinia.md) | Web UI as a separate SPA (`kumoren-ui`) on Vue 3, Nuxt and Pinia |
| [0037](0037-repository-boundaries.md) | Repository boundaries, N/N−1 contracts and a release train |
| [0038](0038-module-contracts.md) | Bounded contexts, vertical slices and replaceable adapters |
| [0039](0039-verification-reserve.md) | Protected verification reserve on the hold tree (Software Factory pack) |

## Post-probe amendments

The same record numbers preserve the original decisions. Compare with `5d6d9df` for the
superseded wording. No release or owner sign-off is implied. In particular:

- 0001/0025 narrow shell use; 0020 keeps memory external behind 0038.
- 0022/0026/0029/0034 replace local ACK, unconditional send and archive-only recovery assumptions.
- 0019/0030 replace inferred billing; 0031/0032/0033 separate capacity, admission and cutover.
- 0035/0037 tie provenance and compatibility to the [release gates](../spec/16-acceptance-and-release.md).
