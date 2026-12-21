# ADR-0013: Separate control plane and compute plane

Status: proposed (20 December 2026); amended 20 December 2026.

## Context
Directing work is light and must stay reachable; builds, tests and training are heavy and must be queued, limited and accounted. Mixing them oversizes agents or starves them.

## Decision
- Control plane: hub, gateways, agent pods (light commands only). Compute plane: separate CPU/GPU pool with Oban admission and hub quotas. GPU, above-pod-limit or multi-minute work goes to compute.
- Job spec `kumoren.dev/job/v1` via the `compute` MCP server (`job.submit`, `job.status`, `job.logs`, `job.cancel`); digest images, immutable inputs, credential names only ([§10](../spec/10-models-and-compute.md)). Job tokens expire by the deadline and are revoked at job end.
- Submit ends the turn with a checkpoint; `job.finished` wakes a continuation ([§10.14](../spec/10-models-and-compute.md#1014-job--checkpoint-join-b07)).
- Executors are hub modules ([ADR-0018](0018-hub-and-ui-elixir-liveview.md)): `kubernetes` and `local`; `slurm`, `ssh`, pull runners and interactive sessions later.
- Jobs never sync back into a live workspace. No DAG engine, Ray or Slurm core.

## Consequences
- Long jobs cost no agent compute; GPU use is accounted per team. Databricks patterns: [references.md](../references.md).
