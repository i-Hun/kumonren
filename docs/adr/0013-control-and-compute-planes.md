# ADR-0013: Separate control plane and compute plane

Status: proposed 2026-12-20; amended 2026-12-20 and 2026-12-21 (no longer tied to Oban and Ecto, [ADR-0044](0044-gleam-core-elixir-packages.md)).

## Context
Directing work is light and must stay reachable; builds, tests and training must be queued, limited and accounted.

## Decision
- Control plane: hub, gateways, agent pods (light commands only). Compute plane: separate CPU/GPU pool, admission through the PostgreSQL job queue, hub quotas. GPU, above-pod-limit or multi-minute work goes to compute.
- Job spec `kumonren.dev/job/v1` via the `compute` MCP server (`job.submit`, `job.status`, `job.logs`, `job.cancel`); digest images, immutable inputs, credential names only ([§10](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/10-models-and-compute.md)). Job tokens expire by the deadline, revoked at job end.
- Submit ends the turn with a checkpoint; `job.finished` wakes a continuation ([§10.14](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/10-models-and-compute.md#1014-job--checkpoint-join-b07)).
- Executors are hub modules ([ADR-0018](0018-hub-gleam-otp.md)): `kubernetes`, `local`; later `slurm`, `ssh`, pull runners, interactive sessions.
- Jobs never sync back into a live workspace. No DAG engine, Ray or Slurm core.

## Consequences
- Long jobs cost no agent compute; GPU accounted per team. Databricks patterns: [references.md](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/references.md).
