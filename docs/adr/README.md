# Architecture decision records

Short records of key decisions. Format: context, decision, rejected alternatives, consequences.

| ADR | Title |
|---|---|
| [0001](0001-control-plane-and-runtime-boundary.md) | Control plane and agent runtime boundary |
| [0002](0002-language-gleam-on-beam.md) | Hub language: Gleam on BEAM |
| [0003](0003-two-deployment-modes.md) | Two deployment modes from one code base |
| [0004](0004-state-in-postgres.md) | All platform state in one PostgreSQL |
| [0005](0005-access-layer-and-policy-engine.md) | Access layer and policy engine |
| [0006](0006-mcp-hub.md) | MCP hub: agentgateway plus our catalog and vault |
| [0007](0007-model-gateway.md) | Model gateway |
| [0008](0008-code-sandbox.md) | Where code runs: terminal container and compute plane |
| [0009](0009-observability-and-evals.md) | Observability and evals |
| [0010](0010-frontend-lustre.md) | Frontend: Lustre (Gleam), React only as an exit |
| [0011](0011-install-helm-without-operator.md) | Install: Helm chart and in-hub reconcile, no CRD operator |
| [0012](0012-license-open-core.md) | License and open-core boundary |
| [0013](0013-control-and-compute-planes.md) | Separate control plane and compute plane |
| [0014](0014-agent-runtime-hermes-python.md) | Agent runtime: Hermes in Python now, Gleam runtime as a second implementation |
