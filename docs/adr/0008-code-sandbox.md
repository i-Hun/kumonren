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
  offers it. Single-node mode uses rootless Podman with the same images.
- No warm pools in v1.

## Rejected
- Requiring gVisor/Kata: needs node-level installation or `/dev/kvm`; blocks
  installs on many clusters.
- Requiring a sandbox CRD controller in v1: cluster-scoped approvals; kept as an
  optional driver.
- Running shell in the `agent` container next to the turn token.
- A fresh sandbox per turn: loses the working directory and installed packages
  that make a personal agent useful.
