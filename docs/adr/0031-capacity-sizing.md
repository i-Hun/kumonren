# ADR-0031: Capacity sizing per dimension, then reserve and HA

Status: accepted 2026-12-20. Closes review B11.

## Context
Sizing checked only CPU and counted accounts as turns.

## Decision
- Size from awake pods `P` in the busiest 15 minutes, never accounts.
- Take the maximum node count across CPU, memory, pods, IPs, storage; then add burst reserve, one node for loss, two failure domains.
- `runtime.max_awake` queues excess wakes; recompute before each wave (G4).
- Rules: [§14](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/14-performance-and-quality.md).

## Consequences
- Preflight checks quota and LimitRange (`PF-K8S-04`); pod IP capacity needs a dated cluster-team report (§11.13).
