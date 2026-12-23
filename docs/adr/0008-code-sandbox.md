# ADR-0008: Where code runs: terminal container and compute plane

Status: proposed 2026-12; revised 2026-12-20. Replaced since: the driver in the hub and Podman by the launcher ([ADR-0041](0041-launcher-and-volumes.md)); the terminal container and its socket by a sandbox of its own ([ADR-0045](0045-openshell-sandbox.md), [ADR-0046](0046-kubernetes-sandbox-pod-per-agent.md)).

## Context
Agents run untrusted commands; the engine and its turn token must stay out of reach.

## Decision
- Light commands: personal pod `terminal`, no turn token, non-root, read-only root except `/sandbox` and scratch, no capabilities, seccomp `RuntimeDefault`, small limits, per-command timeout.
- Heavy work, headless browsers: compute jobs ([ADR-0013](0013-control-and-compute-planes.md)).
- Egress default-deny via proxy allow-list ([ADR-0050](0050-sandbox-egress.md)); gVisor/Kata optional.
- Only the hub driver (namespaced Kubernetes or rootless Podman) controls lifecycle; access via the [ADR-0025](0025-terminal-file-boundary.md) exec socket. No warm pools in v1.

## Consequences
- Both drivers tested: no access to private HOME or trusted packages, no proxy bypass, no forged commands.
