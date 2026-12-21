# Architecture decision records

- [0001](0001-control-plane-and-runtime-boundary.md) Control plane and runtime boundary — proposed
- [0002](0002-language-gleam-on-beam.md) Gleam on BEAM/OTP — accepted
- [0003](0003-two-deployment-modes.md) Two deployment modes — proposed
- [0004](0004-state-in-postgres.md) State in PostgreSQL and object storage — proposed
- [0005](0005-access-layer-and-policy-engine.md) Access layer and policy engine — proposed
- [0006](0006-mcp-hub.md) MCP hub — proposed
- [0007](0007-model-gateway.md) Model gateway — proposed
- [0008](0008-code-sandbox.md) Terminal container and compute plane — proposed
- [0009](0009-observability-and-evals.md) Observability and evals — proposed
- [0010](0010-frontend-lustre.md) Frontend: Lustre — superseded by 0018, then 0036
- [0011](0011-install-helm-without-operator.md) Helm install, no CRD operator — proposed
- [0012](0012-license-open-core.md) Open-core licence — superseded by 0021
- [0013](0013-control-and-compute-planes.md) Control and compute planes — proposed
- [0014](0014-agent-runtime-hermes-python.md) Kumoren Engine, native Gleam loop — accepted
- [0015](0015-reference-platforms.md) Reference platforms — proposed
- [0016](0016-registry-in-hub-postgres.md) Registry in hub PostgreSQL — proposed
- [0017](0017-task-workspace.md) Team board and private Planner — proposed
- [0018](0018-hub-and-ui-elixir-liveview.md) Gleam hub, Wisp/Mist, Oban OSS — accepted for backend; UI superseded by 0036
- [0019](0019-review-items-and-v1-guards.md) Review items and v1 guards — proposed
- [0020](0020-memory-layer.md) Replaceable memory layer — proposed
- [0021](0021-fully-open-source.md) Fully open source — proposed
- [0022](0022-background-start-check-and-revocation.md) Background start check and revocation — accepted
- [0023](0023-synchronous-delegation-v1.md) Synchronous delegation in v1 — accepted
- [0024](0024-private-team-agent-state-single-steward.md) Private team-agent state, single steward — proposed
- [0025](0025-terminal-file-boundary.md) Terminal file boundary — accepted
- [0026](0026-hub-leadership-sessions-epoch.md) Hub leadership and epochs — accepted
- [0027](0027-job-checkpoint-join-one-database.md) Job/checkpoint join, one database — accepted
- [0028](0028-workspace-snapshots-two-archives.md) Workspace snapshots — accepted
- [0029](0029-backup-and-restore-topology.md) Backup and restore — accepted
- [0030](0030-model-endpoints-gateway-no-default.md) Model endpoints, no default model — accepted
- [0031](0031-capacity-sizing.md) Capacity sizing — accepted
- [0032](0032-install-checks-split-oidc-default.md) Install checks, OIDC default — accepted
- [0033](0033-pilot-cutover-and-rollback.md) Pilot cutover and rollback — accepted
- [0034](0034-approval-card-and-scopes.md) Approval card and scopes — accepted
- [0035](0035-provenance-modes.md) Provenance modes — accepted
- [0036](0036-web-ui-vue-nuxt-pinia.md) Web UI on Vue, Nuxt, Pinia — accepted
- [0037](0037-repository-boundaries.md) Repository boundaries and release train — accepted
- [0038](0038-module-contracts.md) Bounded contexts and vertical slices — accepted
- [0039](0039-verification-reserve.md) Verification reserve — accepted

Post-probe amendments keep their numbers; compare `5d6d9df` for superseded wording. No release or
owner sign-off is implied. Release gates: [chapter 16](../spec/16-acceptance-and-release.md).
