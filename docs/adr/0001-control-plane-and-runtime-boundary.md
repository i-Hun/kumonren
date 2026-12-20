# ADR-0001: Control plane and agent runtime boundary

> Post-probe amendment to `5d6d9df`: §6 limits persistent personal workspaces to one caller. Team and service invocations cannot share writable state.

Status: proposed (December 2026); revised 20 December 2026. The baseline
runtime changed from a stateless worker pool to one sleeping agent pod per
agent. The pool is a rejected alternative.

Amended 20 December 2026: the pod per agent with a persistent `KUMOREN_HOME` was re-confirmed after review ([ADR-0019](0019-review-items-and-v1-guards.md), item 9).

## Context
A personal agent is valuable because it has a place of its own: a working
directory that survives between messages, packages it installed, files it is
editing, background processes, its own schedule. A stateless worker pool with a
throw-away sandbox per turn would lose local working state and require repeated
setup. The workspace is private to the agent; the hub owns schedules, durable
session state and recovery. Isolation must survive untrusted terminal commands.

Verify quota and independent network capacity before sizing (§11, §14). Variants are compared by cost at the real share
of agents that are awake at the same time (architecture, section 5).

## Decision
- A stateful **hub** (control plane) holds one actor per *active* agent. The
  actor serializes that agent's turns (mailbox). Registry, access, schedules,
  quotas, audit and the conversation record live in PostgreSQL.
- Each personal, team or service agent gets an **agent pod** that runs Kumoren Engine
  in `agent`, with a private `KUMOREN_HOME=/home/agent/.kumoren` and a short-lived
  turn token. For personal pods only, the separate `terminal` runs light commands without that token,
  shares only work data and uses the egress proxy. Team and service pods omit the terminal,
  its socket and writable work mounts; reject delegated shell and legacy shared state too.
  Verify the [§6.2 boundary](../spec/06-hermes-lifecycle.md#62-pod-composition) on warm reuse and restore.
- The pod **scales to zero** under the [§6.5 sleep guards](../spec/06-hermes-lifecycle.md#65-wake-and-sleep),
  never on idle time alone with unconfirmed processes. The hub commits `home` at turn boundaries
  and both archives on sleep or explicit save (ADR-0028). On a message, schedule
  or job completion, the pod restores only a signed, ACL-filtered view from the hub.
- Heavy work (builds, test suites, training, long scripts) does not run in the
  agent pod. The agent submits it as a job to the compute plane
  ([ADR-0013](0013-control-and-compute-planes.md)); the agent pod sleeps while
  the job runs.
- MVP: **one active hub replica plus a standby.** Leadership is a PostgreSQL
  advisory lock. The leader's epoch number is carried in turn tokens and checked
  on writes, so a paused former leader cannot commit. The per-agent lease table
  is not built until one BEAM node is no longer enough.

## Rejected
- Always-on pod per user: 1,000 idle engine instances, about 6× the compute of
  the chosen variant at the same price assumptions (architecture, section 5).
- **Stateless worker pool** (the previous baseline). Cheaper in compute
  (about 4× less than sleeping pods), but loses the working directory and
  running processes between turns. Chat does not get a second execution path.
- Per-user persistent volume (PVC) instead of object-store snapshots: block
  storage provisioned for every registered user costs more than all agent
  compute, and attach/detach pins pods to nodes. Kept as an option for teams
  with large workspaces.
- Several active hub replicas with per-agent leases in the MVP: the lease table,
  inbox table and `LISTEN/NOTIFY` routing are needed only when one node cannot
  host all actors, and one BEAM node hosts hundreds of thousands of processes.

## Consequences
- The number of pods follows the number of *awake* agents (about 100–170 at
  peak for 1,000 users), not headcount. The hub creates and deletes pods in its
  namespace (already in its namespace-scoped Role).
- The first message after sleep waits for wake-up: pod start plus snapshot
  restore, target ≤10 s at p95 for workspaces under 2 GB. The UI wakes the pod
  ahead of time when the user opens a chat.
- A crash can lose unsaved files. After pod loss or hub failover, the new leader
  fences stale attempts, reconciles external effects and resumes eligible work
  from hub records, never by blindly replaying a turn (ADR-0026).
- Engine upgrades use explicitly pinned images and compatible home formats.

## Would change it
- Measured wake-up p95 above 10 s for typical workspaces → warm-pod pool or PVCs.
- Peak awake share well above 25 % of daily active users → reassess pod capacity
  and scheduling, not the engine boundary.
- One hub node CPU-bound, or a zero-downtime hub requirement → per-agent leases
  across active replicas.