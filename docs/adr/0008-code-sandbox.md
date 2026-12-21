# ADR-0008: Where code runs: terminal container and compute plane

Status: proposed (December 2026); revised 20 December 2026.

## Context
Agents run untrusted commands; the engine and its turn token must stay out of reach.

## Decision
- Light commands: personal pod `terminal` with no turn token, non-root, read-only root except `/work` and scratch, no capabilities, seccomp `RuntimeDefault`, small limits, per-command timeout.
- Heavy work and headless browsers: compute jobs ([ADR-0013](0013-control-and-compute-planes.md)).
- Egress default-deny via the proxy allow-list; gVisor/Kata optional, never required.
- Only the hub driver (namespaced Kubernetes or rootless Podman) controls lifecycle; access via the exec socket of [ADR-0025](0025-terminal-file-boundary.md). No warm pools in v1.

## Consequences
- Both drivers are tested: no access to private HOME, trusted packages, proxy bypass or forged commands.
