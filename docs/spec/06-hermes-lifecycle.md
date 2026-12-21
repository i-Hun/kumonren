# 6. Kumoren Engine lifecycle

Containers drop all capabilities incl. NET_RAW, no privilege escalation, seccomp `RuntimeDefault`; no bearer on loopback.

## 6.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table); [Hermes](hermes-probe.md): comparison only.

Each invocation recovers from hub records, never replays: verify token, epochs, `mdl`; reject unknown tools or bad batches before dispatch; parallel reads only; never retry ambiguous effects; bounded observations keep lineage and taint; stop, denial or lost authority override the model. One MCP connection per turn credential. No hooks, plugins or executable skills.

## 6.2 Pod composition

≤ 1 pod per agent; hub-rendered spec. **Team and service agents:** no `terminal`, `exec`, socket, writable `/work` or shell/file/background tools (refused at admission, dispatch, restore); empty `work` archive; fresh invocation per caller context (§8.5); unprovable cleanup → destroy pod.

| Container | User | Holds |
|---|---|---|
|`restore` (init): verify, unpack, render|10001, `fsGroup` 20000|5-min restore handles|
|`agent`: Engine, snapshotter|10001|`KUMOREN_HOME=/home/agent/.kumoren`, pod credential, turn token|
|`terminal`: `kumoren-exec`, `HOME=/tmp/terminal-home`|10002|nothing secret|

Per-wake 256-bit pod credential only in `agent`; `shareProcessNamespace: false`; read-only root; gVisor/Kata optional ([ADR-0008](../adr/0008-code-sandbox.md)); command timeout 120 s (max 10 min); one effect each.

## 6.3 Agent and terminal boundary (closes B05)

**Rule:** `terminal` is reached only through `kumoren-exec`: a file boundary with no turn token and no listening sockets; the shared network namespace is not the boundary ([ADR-0025](../adr/0025-terminal-file-boundary.md)).

### 6.3.1 What each side may touch

| Path | `agent` | `terminal` |
|---|---|---|
|`KUMOREN_HOME`, `config.yaml` (ro), `skills/` (data)|yes|no|
|`/work`|data only|rw, personal only|
|`/run/kumoren`|rw|no|
|`exec.sock`|client|listens|
|credentials|yes|no|

No code or config from `/work`, no link traversal; commands only in `terminal`, else `terminal_unavailable`.

### 6.3.2 Sockets and the shared loopback

`agent` listens on no port. Exec requests carry a per-wake key worthless at the hub.

### 6.3.3 Checks

Every restore: signed manifest and view digests (§8.4.5); no absolute, `..`, hard-link, device or setuid entries; no symlinks in `home`, `work` links stay inside; no `config.yaml`, `plugins/`, `hooks/`, `state.db` in `home`. Postflight and 1 % of wakes: `terminal` cannot see `KUMOREN_HOME`, `/run/kumoren`, agent processes or ports; tokenless calls → `401`. Bad restore → `restore_rejected`; failed postflight blocks agents ([§12](12-installation.md)).

## 6.4 Volumes

`home` (`workspace.home_max_bytes` 512 MiB, agent only), `profile` (16 MiB, ro), `work` (`workspace.max_bytes` 5 GiB, shared), `exec` 1 MiB, `run` 8 MiB, `tmp` 256 MiB, `pod-credential` (agent only), `restore-auth` (init only), `ca-bundle`. Only `home` and `work` persist; no PVCs ([ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md)).

## 6.5 Wake and sleep

### 6.5.1 Wake triggers and the start sequence

Non-interactive wakes (delegated too) pass the background start check ([§5](05-identity-and-security.md)). Sequence: wake slot (`runtime.max_concurrent_wakes` 20, 4 per node) → image (team pin, else global) → pin head, build signed view → create pod → restore → [register](04-planes-and-contracts.md#451-endpoints) (mismatch → `stale_restore`) → `awake_idle`. Deadline 60 s; p95 ≤ 10 s under 2 GiB, full restore.

### 6.5.2 State machine

States: `asleep`, `waking`, `awake_idle`, `busy`, `background`, `draining`, `saving`, `save_failed`, `wake_failed`, `suspended`, `deleted`; only the epoch-checked session actor writes them.

- Wake: check deferred → back-off; revoked → `suspended`; restore failure or 60 s → `wake_failed`, one retry after 30 s.
- `busy` ends only after `home` commits; third save failure or size → `save_failed`.
- Idle `runtime.idle_timeout` 12 min (10–15) → `draining` → SIGTERM, 20 s, SIGKILL → `saving` → `asleep`.
- `save_failed` retries every 5 min for `snapshot.retry_window` 30 min, then the admin decides.
- Lost pod → `asleep` via [§4.6](04-planes-and-contracts.md#46-turn-lifecycle), no replay.

No pod deletion before its last commit, except audited or fencing.

### 6.5.3 What the user sees

State, unsaved files.

## 6.6 Snapshots: two archives, one manifest, generations (closes B08)

[ADR-0028](../adr/0028-workspace-snapshots-two-archives.md).

### 6.6.1 Two archives

`home` (`KUMOREN_HOME` minus trusted mounts and SQLite) at every turn end; `work` (`/work` minus ignore patterns) on sleep, save, `job_input`, reset, terminal paused ≤ 60 s else `fuzzy`. Keys: `snapshots/<agent_id>/{home,work}/<generation>-<sha256>.tar.zst`.

### 6.6.2 Manifest and generation

Signed manifest (`workspace_manifests`): `generation`, `parent_generation`, `reason`, both archive digests, `work_dirty`, `home_format`, `epoch`, lineage. Head: `agent_snapshot_head`.

### 6.6.3 Commit protocol

Idempotent by `snapshot_request_id` ([§4.5.1](04-planes-and-contracts.md#451-endpoints)): begin (bound digest, 10-min upload) → PUT to hub with `x-amz-checksum-sha256` → commit verifies both archives → one transaction: epoch check, CAS on `parent_generation` (`generation_conflict`; after restore `workspace_restored`). Uncommitted uploads expire in 24 h.

### 6.6.4 Unsaved state

Turn end compares `/work` digests within 2 s, else `unknown`; neither `dirty` nor `unknown` is "saved".

### 6.6.5 Durability promises

Only committed `/work` is durable. Jobs need a pinned consistent `job_input` ([§10](10-models-and-compute.md)); task output a pinned save ([§7](07-team-agents-and-tasks.md)). "Saved" needs a `workspace.save` receipt.

### 6.6.6 Limits, retention and restore points

`home_too_large` keeps head; `work_too_large` → `save_failed`. Keep `snapshot.keep_generations` 10 plus daily for `snapshot.keep_days` 7. Restore adds a `restore_point` generation, reset empties `work`; memory is not rolled back ([§8](08-memory-and-knowledge.md)).

## 6.7 Resume API

### 6.7.1 Checkpoints

`AwaitingResult`: one effect, `operation_key` bound to turn, call, tool and arguments digest; `pending_approval`, `pending_job` or `pending_call`; commit `home`; checkpoint row persisted in one fenced transaction (§4.11.4). No committed checkpoint, no yield.

### 6.7.2 Continuation turn

New invocation ([§10.14](10-models-and-compute.md#1014-job--checkpoint-join-b07)) consumes the recorded result once. Older generation → `stale_workspace`; reuse → `already_resumed`; reset session → `orphaned`; wrong `mdl` fails.

### 6.7.3 Lifecycle endpoints

Pod side: [§4.5](04-planes-and-contracts.md#45-runtime-api-v1); background processes die at their Hub deadline; `409 busy` while live. User side, under `/api/v1/agents/{id}`: `GET /runtime`, `POST :wake`/`:sleep`, `POST /workspace:save`, `GET /snapshots`, `POST /snapshots/{generation}:restore`, `POST /workspace:reset`, `GET /workspace:export`, `POST /session:reset`.

## 6.8 Runtime rollout

![Runtime rollout](mockups/21-runtime-rollout.png)

### 6.8.1 Model

`runtime.images`, `runtime.global`, `runtime.pins[team]`, `runtime.pin_mode` (`next_wake` or `drain_idle`); images change only at wake ([ADR-0019](../adr/0019-review-items-and-v1-guards.md)); hub R serves R, R−1 ([§4.10](04-planes-and-contracts.md#410-versioning-and-compatibility)).

### 6.8.2 Eval gate

A digest is eligible for global or pin only after skill suites, safety 100 %, B05 probes and a wake test pass ([§14](14-performance-and-quality.md)).

### 6.8.3 Progress and rollback

Rollback moves the pin; old pods drain when idle, `force_drain` saves and sleeps now.

### 6.8.4 `KUMOREN_HOME` written by a newer Kumoren Engine

Manifests record `engine_version` and `home_format`; a newer `home_format` holds the agent back (sticky) until the admin keeps it or restores an older generation (audited); `state.db` is rebuilt.

### 6.8.5 Screen 21: runtime rollout

API: `/api/v1/admin/runtime/…`, `/api/v1/teams/{team_id}/runtime-pin`. Platform admin all, team admin own pin, auditor read-only; ungated pin refused.

## 6.9 Failure modes

Pull failure → `wake_failed`; mismatch → `restore_rejected`; store down → `store_unavailable`; failover → CAS.

## 6.10 Acceptance

Terminal cannot write home or config; no loopback port, `401`; bad entries rejected; planted code inert; turn end keeps `work`; kill loses only unsaved `/work`; no job without `job_input`; store down keeps pod; continuation once, `stale_workspace`; gateway-only approvals; pins scoped, holds listed; 20 wakes p95 ≤ 10 s; `already_resumed`; wrong `mdl` fails; one result after crash, AT-B04; callers isolated; one spawn, deadline kill; overflow keeps work; GC races refused; expired handles fail; Podman boundary; one recovery.

## 6.11 Decision records

[ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md), [0008](../adr/0008-code-sandbox.md), [0014](../adr/0014-agent-runtime-hermes-python.md), [0019](../adr/0019-review-items-and-v1-guards.md), [0022](../adr/0022-background-start-check-and-revocation.md), [0026](../adr/0026-hub-leadership-sessions-epoch.md), [0027](../adr/0027-job-checkpoint-join-one-database.md); created [0025](../adr/0025-terminal-file-boundary.md), [0028](../adr/0028-workspace-snapshots-two-archives.md).
