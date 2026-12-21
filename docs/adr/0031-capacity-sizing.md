# ADR-0031: Capacity sizing per dimension, then reserve and HA

Status: accepted (20 December 2026). Closes review B11. Post-probe amendment to `5d6d9df`.

## Context
Sizing checked only CPU and counted accounts as turns.

## Decision
- Size from awake pods `P` at the busiest 15 minutes, never accounts.
- Take the maximum node count across CPU, memory, pods, IPs and storage.
- Then add burst reserve, one node for loss, and two failure domains.
- `runtime.max_awake` queues excess wakes; recompute before each wave (G4).
- Rules: [chapter 14](../spec/14-performance-and-quality.md).

## Consequences
- Preflight reports pod IP limits (`PF-K8S-04`).
