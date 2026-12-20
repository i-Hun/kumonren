# ADR-0001: Control plane and agent runtime boundary

Status: proposed (December 2026); revised 20 December 2026. The baseline
runtime changed from a stateless worker pool to one sleeping agent pod per
user. The pool is kept as the alternative.

Amended 20 December 2026: the pod per agent with a persistent `HERMES_HOME` was re-confirmed after review ([ADR-0019](0019-review-items-and-v1-guards.md), item 9).

## Context
A personal agent is valuable because it has a place of its own: a working
directory that survives between messages, packages it installed, files it is
editing, background processes, its own schedule. A stateless worker pool with a
throw-away sandbox per turn loses all of that. To run Hermes in such a pool,
its file model (sessions, memory files, skills directory, cron store) has to be
redirected to a storage API. That is a rewrite of a large part of Hermes, not an
adapter.

Hermes upstream is a single-tenant personal agent. Its `SECURITY.md` treats
OS-level isolation as the load-bearing security boundary, and its own hosted
service gives every user a separate machine (architecture, section 17).

Namespace resource quota is not a constraint here: it is sized by the install
preset and raised on request. Variants are compared by cost at the real share
of agents that are awake at the same time (architecture, section 5).

## Decision
- A stateful **hub** (control plane) holds one actor per *active* agent. The
  actor serializes that agent's turns (mailbox). Registry, access, schedules,
  quotas, audit and the conversation record live in PostgreSQL.
- Each personal or team agent gets an **agent pod** that runs Hermes unchanged
  against its own **workspace** (Hermes home directory plus working files).
  The pod has two containers: `agent` (Hermes, holds the short-lived turn
  token) and `terminal` (shell for light commands, no token, shared workspace
  volume, egress through the proxy).
- The pod **scales to zero**. After 10–15 minutes with no turn, no open
  interactive session and no running foreground process, the pod is stopped.
  The workspace is saved to the object store as a content-addressed,
  deduplicated snapshot at every turn end and on sleep. On the next message,
  scheduled job or job completion the hub starts the pod and restores the
  snapshot.
- Heavy work (builds, test suites, training, long scripts) does not run in the
  agent pod. The agent submits it as a job to the compute plane
  ([ADR-0013](0013-control-and-compute-planes.md)); the agent pod sleeps while
  the job runs.
- MVP: **one active hub replica plus a standby.** Leadership is a PostgreSQL
  advisory lock. The leader's epoch number is carried in turn tokens and checked
  on writes, so a paused former leader cannot commit. The per-agent lease table
  is not built until one BEAM node is no longer enough.

## Rejected
- Always-on pod per user: 1,000 idle Python processes, about 6× the compute of
  the chosen variant at the same price assumptions (architecture, section 5).
- **Stateless worker pool** (the previous baseline). It stays as the alternative
  implementation behind the runtime contract. It is the cheapest in compute
  (about 4× less than sleeping pods), but it has no persistent working directory
  or background processes, and Hermes needs its file model rewritten behind a
  storage API. Chosen if a customer has agents that only chat and call tools at
  very large scale.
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
- Work since the last snapshot is lost if a pod crashes mid-turn; the turn is
  retried from the conversation record in the hub.
- Hermes upgrades are image upgrades; there is no storage adapter to maintain.
- Hub failover takes seconds (the standby takes the lock); turns in flight are
  retried.

## Would change it
- Measured wake-up p95 above 10 s for typical workspaces → warm-pod pool or PVCs.
- Peak awake share well above 25 % of daily active users → stateless pool for
  chat-only agents.
- One hub node CPU-bound, or a zero-downtime hub requirement → per-agent leases
  across active replicas.
