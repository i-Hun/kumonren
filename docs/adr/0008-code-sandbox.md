# ADR-0008: Code execution sandbox

Status: proposed (December 2026)

## Decision
Shell, code and browser run in short-lived sandboxes: hardened unprivileged
pods (non-root, read-only root, no capabilities, seccomp, deadline) or rootless
containers in single-node mode; default-deny egress through an egress proxy with
a domain allow-list; gVisor/Kata via `runtimeClassName` when the cluster already
offers it. No warm pools in v1.

## Rejected
- Requiring gVisor/Kata: needs node-level installation or `/dev/kvm`; blocks
  installs on many clusters.
- Requiring a sandbox CRD controller in v1: cluster-scoped approvals; kept as an
  optional driver.
- Running tools inside the agent worker.
