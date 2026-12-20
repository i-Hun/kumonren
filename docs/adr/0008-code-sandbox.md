# ADR-0008: Where code runs: terminal container and compute plane

Status: proposed (December 2026); revised 20 December 2026 for the agent pod
(ADR-0001) and the compute plane (ADR-0013).

## Decision
- **Light commands** (file edits, `git`, search, short scripts) run in the
  `terminal` container of the user's agent pod: the same pod as Kumoren Engine but a
  separate container without the turn token, non-root, read-only root file
  system except shared `/work` and dedicated scratch space, no capabilities, seccomp `RuntimeDefault`, small
  CPU/RAM limit and a per-command timeout.
- **Heavy work and headless browsers** run as jobs (interactive sessions later) on
  the compute plane (ADR-0013) in the same kind of hardened container.
- Egress everywhere is default-deny through the egress proxy with a domain
  allow-list. gVisor/Kata via `runtimeClassName` when the cluster already
  offers it. Only the Hub driver controls lifecycle (§4.2): namespaced Kubernetes
  or rootless Podman under a dedicated host account, same images and isolation.
  Use the authenticated per-wake exec socket of [ADR-0025](0025-terminal-file-boundary.md),
  never a driver socket or agent listener. Test both drivers: terminal cannot reach
  private HOME, install trusted packages or bypass the proxy or forge a command after a wake.
- No warm pools in v1.

## Rejected
- Requiring gVisor/Kata: needs node-level installation or `/dev/kvm`; blocks
  installs on many clusters.
- Requiring a sandbox CRD controller in v1: cluster-scoped approvals; kept as an
  optional driver.
- Running shell in the `agent` container next to the turn token.
- A fresh sandbox per turn: loses the personal working directory. Temporary
  packages live in disposable scratch, never restored as trusted code.
