# Architecture decision records

Short records of key decisions. Format: context, decision, rejected alternatives, consequences.

| ADR | Title |
|---|---|
| [0001](0001-control-plane-and-runtime-boundary.md) | Control plane and agent runtime boundary |
| [0002](0002-language-gleam-on-beam.md) | Hub language: Gleam on BEAM (superseded by 0018) |
| [0003](0003-two-deployment-modes.md) | Two deployment modes from one code base |
| [0004](0004-state-in-postgres.md) | All platform state in one PostgreSQL |
| [0005](0005-access-layer-and-policy-engine.md) | Access layer and policy engine |
| [0006](0006-mcp-hub.md) | MCP hub: agentgateway plus our catalog and vault |
| [0007](0007-model-gateway.md) | Model gateway |
| [0008](0008-code-sandbox.md) | Where code runs: terminal container and compute plane |
| [0009](0009-observability-and-evals.md) | Observability and evals |
| [0010](0010-frontend-lustre.md) | Frontend: Lustre (Gleam), React only as an exit (superseded by 0018) |
| [0011](0011-install-helm-without-operator.md) | Install: Helm chart and in-hub reconcile, no CRD operator |
| [0012](0012-license-open-core.md) | License and open-core boundary (superseded by 0021) |
| [0013](0013-control-and-compute-planes.md) | Separate control plane and compute plane |
| [0014](0014-agent-runtime-hermes-python.md) | Agent runtime: Hermes in Python now, a BEAM runtime as a possible second implementation |
| [0015](0015-reference-platforms.md) | Architecture template: Coder and JupyterHub, GitLab Runner, Databricks plane split |
| [0016](0016-registry-in-hub-postgres.md) | Registry of skills, MCP servers and agent profiles in the hub, modelled on Nacos |
| [0017](0017-task-workspace.md) | Task workspace for people and agents as a hub module |
| [0018](0018-hub-and-ui-elixir-liveview.md) | Hub and UI in Elixir: Phoenix LiveView, Oban, Ecto |
| [0019](0019-review-items-and-v1-guards.md) | External review: v1 scope cuts, guards, stateless chat agent rejected |
| [0020](0020-memory-layer.md) | Memory as a separate layer: levels, carriers, governed promotion |
| [0021](0021-fully-open-source.md) | Fully open source: no enterprise edition, no vendor dependencies |
