# ADR-0001: Control plane and agent runtime boundary

Status: proposed (December 2026)

## Context
A personal agent per employee invites "one pod per user". At ~1,000 users
always-on pods cost hundreds of GB of RAM for idle Python processes; scale-to-zero
pods add multi-second cold starts and a scheduling storm every morning. A naive
stateless pool, on the other hand, loses memory updates when a scheduled job and a
live message of the same agent run at the same time.

## Decision
- A stateful **hub** (control plane) holds one actor per *active* agent. The actor
  serializes that agent's turns (mailbox) and owns its state in PostgreSQL.
- A **stateless runtime pool** of Python workers runs Hermes turns. Workers lease
  turns from the hub (pull), heartbeat to extend the lease and refresh a
  short-lived turn token, checkpoint after each step, end turns that need
  human approval as `pending_approval` (resumed as a continuation turn), read/write agent state only through the hub API and
  return memory changes as versioned patches (compare-and-set in the hub).
- One owner per agent across hub replicas via a lease row in PostgreSQL with a
  fencing epoch checked on every write.
- Dangerous built-in tools run in separate on-demand sandboxes.

## Rejected
- Always-on pod per user: RAM and upgrade cost grow with headcount.
- Scale-to-zero pod per user: cold starts on every first message, morning storm.
- Stateless pool with advisory locks only: works, but every component must
  remember to take the lock; the mailbox makes ordering structural.

## Consequences
- Agent count does not change the number of Kubernetes objects.
- The hub is critical; it must stay small, supervised and horizontally replicated.
- Hermes is used through an adapter; local-file assumptions must be redirected.

## Would change it
Hard per-user OS isolation required by a customer for the reasoning loop itself
(not only for code execution) — then a per-user sandboxed worker becomes an EE tier.
