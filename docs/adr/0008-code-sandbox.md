# ADR-0008: Where code runs: terminal container and compute plane

Status: superseded 2026-12-23 by [ADR-0041](0041-launcher-and-volumes.md) (launcher), [ADR-0045](0045-openshell-sandbox.md) and [ADR-0046](0046-kubernetes-sandbox-pod-per-agent.md) (sandbox) and [ADR-0050](0050-sandbox-egress.md) (network). Heavy work is in [ADR-0013](0013-control-and-compute-planes.md).

## Context
Agents run untrusted commands; the engine and its turn token must stay out of reach.

## Decision
- Light commands: personal pod `terminal`, no turn token, non-root, read-only root except `/sandbox` and scratch, no capabilities, seccomp `RuntimeDefault`, small limits, per-command timeout.
- Heavy work, headless browsers: compute jobs ([ADR-0013](0013-control-and-compute-planes.md)).
- Egress default-deny via proxy allow-list ([ADR-0050](0050-sandbox-egress.md)); gVisor/Kata optional.
- Only the hub driver (namespaced Kubernetes or rootless Podman) controls lifecycle; access via the [ADR-0025](0025-terminal-file-boundary.md) exec socket. No warm pools in v1.

## Consequences
- Both drivers tested: no access to private HOME or trusted packages, no proxy bypass, no forged commands.
