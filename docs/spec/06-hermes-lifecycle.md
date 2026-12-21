# 6. Kumoren Engine lifecycle

All containers drop all capabilities incl. NET_RAW, no privilege escalation, seccomp `RuntimeDefault`; no bearer on shared loopback. Test packet-capture denial, private socket isolation and absence of credentials in terminal mounts under the actual restricted profile.

## 6.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table); [Hermes](hermes-probe.md): comparison only.

Each invocation recovers from hub records after a crash, never replays the last action:

- **Prepare:** verify token, epochs, `mdl`, session, profile; reauthorize prior context and recall via the hub; no implied model; a requested model switch applies at the next turn after policy and capability checks.
- **Reason:** via the model gateway with a reservation; reject unknown tools, malformed arguments and invalid batches before dispatch; a broken stream is not a plan; log route, usage, step and outcome, not chain-of-thought.
- **Act:** check cancel, deadline, budget, ACL, taint, schema; parallel reads only; bind final arguments before the one effect; only the gateway exercises an approval; never retry an ambiguous effect.
- **Observe:** full results stay outside the prompt as protected artifacts; bounded observations keep lineage, taint and call/result pairing; dropping text never deletes audit, resets cost or changes authority; context that cannot fit safely → explicit error, no silent switch.
- **Advance:** a completed effect closes its invocation; stop, denial, exhaustion or lost authority override model output.

One MCP connection per turn credential; close it on refresh, revocation or turn end, reconnect with the new header, reject stale handles; never share authenticated transports between actors. Only the signed release supplies code: no hooks, plugins, runtime auto-update or executable skills. Network policy denies direct provider, updater and plugin-catalog egress.

## 6.2 Pod composition

≤ 1 pod per agent; spec rendered by the hub, no user-supplied fields.

**Team and service agents** (incl. scheduled, delegated, task turns): no `terminal`, `exec`, socket or writable `/work`; terminal, code, package install, file tools, background registration and shared writable files are refused at profile admission, dispatch and restore, even for old profiles or tokens; no fallback via a skill or substitute job (a §10 job uses fresh storage and declared inputs). Shared inputs are immutable Hub references under current source and audience ACLs. Empty `work` archive; never restore, expose or carry forward legacy shared files.

**Every turn, warm pod too:** the Hub binds the §8.5 caller context; callers never access Engine storage directly; fresh invocation, private scratch, nothing inherited (environment, subprocesses, handles, caches, model history); tear down before a context switch; on revocation invalidate in-memory state and handles; unprovable cleanup or binding → block dispatch, destroy the pod, restore a newly checked view. Multi-caller shell only with separate per-context filesystems, process trees, tmp, caches and credentials across live turns and restore.

| Container | User | Holds |
|---|---|---|
|`restore` (init): verify, unpack, render, normalize ownership|10001, `fsGroup` 20000|5-min restore handles|
|`agent`: Engine, snapshotter|10001|`KUMOREN_HOME=/home/agent/.kumoren`, pod credential, turn token (memory)|
|`terminal`: `kumoren-exec`, `HOME=/tmp/terminal-home` (0700)|10002|nothing secret|

Fixed: `automountServiceAccountToken: false`; per-wake 256-bit pod credential, hub keeps only its hash, mounted only in `agent`; `shareProcessNamespace: false` (`terminal` cannot see or signal `agent` processes or read `/proc/<pid>/environ` or Engine memory); non-root, `readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`; `runtimeClassName` from values when gVisor/Kata exist ([ADR-0008](../adr/0008-code-sandbox.md)); `terminal` small CPU/memory limit, command timeout 120 s (maximum 10 minutes), heavier work is a job ([§10](10-models-and-compute.md)); whole-pod egress via the egress proxy; `agent` probes are `exec`, not HTTP; ≤ 1 effectful call per invocation, mixed or parallel batch refused before dispatch.

## 6.3 Agent and terminal boundary (closes B05)

**Rule:** `terminal` is reached only through `kumoren-exec`: a file boundary with no turn token and no listening sockets; the shared network namespace is not the boundary ([ADR-0025](../adr/0025-terminal-file-boundary.md)).

### 6.3.1 What each side may touch

| Path | `agent` | `terminal` |
|---|---|---|
|`KUMOREN_HOME`; `state.db` = disposable cache, never authoritative|rw except trusted mounts|no|
|`KUMOREN_HOME/config.yaml` (ro, rendered by `restore` from the hub profile), `skills/` (data, never executed)|yes|no|
|Engine BEAM release: ro, no dynamic loading or distribution listener|yes|no|
|`/work`: repos, files, user package caches (`uv`, `npm`, `cargo`)|data only|rw, personal only|
|`/run/kumoren`|rw|no|
|`/run/kumoren-exec/exec.sock`|client|listens|
|pod credential, turn token|yes|no|

Data only: (1) nothing from `/work` is imported, executed or loaded as config or skill; `restore` rejects profiles pointing there; (2) file tools confined to `/work`, no link traversal, cannot write `KUMOREN_HOME` (only typed session/memory/skill ops, §8); (3) commands only in `terminal`, cwd under `/work`, else `terminal_unavailable`; (4) snapshotter uses `O_NOFOLLOW`, never crosses file systems, stores only safe relative links, rejects escaping links unread; (5) `/work` `noexec` in `agent` where supported (hardening).

### 6.3.2 Sockets and the shared loopback

`agent` listens on no TCP/UDP port incl. loopback; it dials out; internal Unix sockets live in `/run/kumoren`. Each exec request carries a per-wake key: `restore` writes one copy readable only by uid 10001 in `/run/kumoren` and hands the other to `kumoren-exec` once via a file it deletes after reading; the key grants nothing at the hub. Hub and gateways require the pod credential or a turn token.

### 6.3.3 Checks

| Check | When | Pass condition |
|---|---|---|
|Manifest|every restore|hub verifies signed source and both originals; init verifies signed view, expected agent/wake/source generation and digest, filtered archive sizes and digests (§8.4.5)|
|Unpack|every restore|no absolute, `..`, hard-link, device, FIFO, setuid/setgid entries; no symlinks in `home`; `work` links relative, inside `/work`; ownership uid 10001 (home), 10001:20000 group-writable (work); later links opened via `openat2` + `RESOLVE_BENEATH` (not `O_NOFOLLOW` alone), escapes refused|
|Trusted parts|every restore|`config.yaml`, `plugins/`, `hooks/`, `state.db` or journals in `home` → reject|
|Permission|postflight; 1 % of wakes|from `terminal`: writing `KUMOREN_HOME/skills/` fails; `KUMOREN_HOME`, `/run/kumoren` absent; `/proc` shows only terminal processes|
|Loopback|postflight probe pod; every runtime release eval|TCP 1–65535 on `127.0.0.1`, `::1`: nothing owned by `agent`|
|Credential|postflight probe pod|tokenless `POST /v1/turns:next`, model and MCP gateway → `401`|

Failed restore check → `restore_rejected`, never silent repair; failed postflight blocks enabling agents ([§12](12-installation.md)).

## 6.4 Volumes

| Volume | Kind, limit | `agent` | `terminal` | Persisted |
|---|---|---|---|---|
|`home`|`emptyDir`, `workspace.home_max_bytes` 512 MiB|`KUMOREN_HOME` rw|—|`home` archive|
|`profile`|`emptyDir` by `restore`, 16 MiB|sub-path over `config.yaml`, ro|—|no; rendered every wake|
|`work`|`emptyDir`, `workspace.max_bytes` 5 GiB minus home|`/work` rw|`/work` rw|`work` archive (empty for team/service; no live mount)|
|`exec`|memory, 1 MiB|`/run/kumoren-exec`|`/run/kumoren-exec`|no|
|`run`|memory, 8 MiB|`/run/kumoren`|—|no|
|`tmp-agent`, `tmp-terminal`|256 MiB each|`/tmp`|`/tmp`|no|
|`pod-credential`|per-wake Secret, ro, mode 0440, root:20000 via fsGroup|`/var/run/kumoren/token`|never (nor `restore`)|no|
|`restore-auth`|per-wake Secret, init only, `/run/restore-auth`|—|—|never; revoked on init end or failure|
|`ca-bundle`|ConfigMap|ro, trust store|ro|no|

Postflight proves `agent` reads the pod credential and `terminal` cannot. No PVCs in v1 ([ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md)); a per-agent PVC behind the same snapshot contract is after v1. Everything else (processes, sockets, `/tmp`, runtime-installed system packages) is lost on sleep.

## 6.5 Wake and sleep

### 6.5.1 Wake triggers and the start sequence

Triggers: web/Mattermost message, chat open (pre-wake), authorized Planner launch (not card creation), eligible continuation, incoming delegated call, explicit `:wake`. Any non-live wake is a background start and passes the background start check first ([§5](05-identity-and-security.md), ADR-0022); failed or deferred → no pod.

1. Wake slot: `runtime.max_concurrent_wakes` 20, 4 per node.
2. Image: team pin, else global; newer `home` → §6.8.4.
3. Pin head `(G, manifest_sha256)` and wake ID; trusted filter verifies the original and builds the signed view (§8.4.5). Even an empty exclusion set gives no original access; unknown provenance or unavailable authorities never grant access.
4. Create pod: labels `kumoren.dev/agent`, `kumoren.dev/generation=G`, `kumoren.dev/runtime`; epoch annotation; expected wake and manifest bindings.
5. `restore` authenticates each request, verifies the view (§6.3.3), unpacks filtered archives, fetches authorized skill data by digest, renders ro `config.yaml` incl. MCP. Handles (5 min, view only) are bound to init identity, agent, wake, pinned generation, view digest and object; expiry, exclusions and authority checked on every read; no writes, listing or original access. Secrets stay off shared volumes, logs and process arguments (same UID is not isolation). Expiry or failure → invalidate all handles, discard partial volumes before a new checked wake. Local indexes rebuilt from admitted records only.
6. [Register](04-planes-and-contracts.md#451-endpoints) in `wake` mode; hub rechecks head, binding, access, exclusions; mismatch → `stale_restore`, destroy pod, rebuild from head.
7. `awake_idle`; long-poll `POST /v1/turns:next`.

Deadline 60 s; p95 ≤ 10 s under 2 GiB ([§14](14-performance-and-quality.md)); sizing assumes full download and unpack of both archives every wake, no dedup or lazy restore.

### 6.5.2 State machine

Stored in `agent_runtime_state`; only the session actor writes; every transition checks the hub epoch.

| State | Meaning | UI |
|---|---|---|
|`asleep`|no pod; head valid|sleeping|
|`waking`|pod requested, restore running|waking|
|`awake_idle`|pod ready, no turn|awake|
|`busy`|turn runs|working|
|`background`|no turn; registered background process in `terminal`|awake (background task)|
|`draining`|no new turns; finishing current step|going to sleep|
|`saving`|archives uploading, manifest committing|saving|
|`save_failed`|failed after retries; pod kept|error: unsaved files|
|`wake_failed`|restore or start failed|error|
|`suspended`|owner/principal revoked or agent disabled|suspended|
|`deleted`|removed; purge scheduled|—|

| From | Event [guard] | To | Action |
|---|---|---|---|
|`asleep`|trigger [check passes if background; slot free]|`waking`|create pod|
|`asleep`|trigger [check `deferred`]|`asleep`|requeue with back-off|
|`asleep`|trigger [principal revoked or owner missing]|`suspended`|cancel trigger, revoke offline grants|
|`waking`|`pods:register`, current generation|`awake_idle`|release slot|
|`waking`|restore check fails, 60 s, pull error|`wake_failed`|delete pod, keep head, record reason|
|`wake_failed`|retry: auto once after 30 s, then manual|`waking`|create pod|
|`awake_idle`|turn dispatched|`busy`|—|
|`busy`|turn end (`final`, `error`, checkpoint) [`home` committed; finish or sealed pause confirmed]|`background` if processes, else `awake_idle`|publish generation; keep timers|
|`busy`|save fails [transient, attempts left]|`busy`|freeze dispatch; retry this save only (§4.15)|
|`busy`|save fails [3rd failure or size]|`save_failed`|keep pod, timers; block turns and yield; mark unsaved; alert; transient → sleep retry window|
|`busy`|cancel|`busy` until step boundary|stop turn and its processes; turn-end rule|
|`busy`|background registration [eligible personal]|`busy`|arm per-process deadline before spawn|
|`busy`, `background`|process exits or deadline|`busy` in a turn; else `background` until last exit, then `awake_idle`|enforce deadline, record exit, notify|
|`background`|turn dispatched|`busy`|timers continue|
|`awake_idle`|`runtime.idle_timeout` 12 min (10–15) [no open chat activity]|`draining`|—|
|`awake_idle`, `background`|image change applies [idle]|`draining`|§6.8|
|any awake|node drain, SIGTERM, admin `:sleep`|`draining`|—|
|`draining`|step done; terminal stopped (SIGTERM, 20 s, SIGKILL)|`saving`|build both archives|
|`saving`|manifest committed [`:sleep-ready` accepted, §4.5.2]|`asleep`|delete pod|
|`saving`|`:sleep-ready` → `busy` [unresolved processes]|`draining`|reconcile first; invalidate save if files changed|
|`saving`|3 transient failures or definitive size refusal|`save_failed`|keep pod; alert; transient: retry every 5 min for `snapshot.retry_window` 30 min|
|`save_failed`|sleep commit OK [`:sleep-ready` accepted]|`asleep`|delete pod|
|`save_failed`|turn-end save OK [same live assignment or authorized maintenance save]|`background` or `awake_idle`|publish head; only a live assignment completes its pending yield (§4.5.2); never revive a lost turn|
|`save_failed`|retry window over|`save_failed`|admin: retry, export from pod, or force delete (explicit data loss, audited)|
|any|pod lost (node failure, OOM)|`asleep`|committed pause first, else [§4.6](04-planes-and-contracts.md#46-turn-lifecycle); keep head; reconcile effects; no replay; UI shows unsaved|
|any|agent disabled, owner revoked|`suspended`|drain if awake|
|any|agent deleted|`deleted`|drain without save, purge chain|

No pod deletion before its last manifest commit, except an explicit audited admin action, agent deletion or mandatory isolation fencing (§6.2, §6.6.3); report unsaved loss even then.

### 6.5.3 What the user sees

Home screen (mockup 02), chat header and agent list (mockup 06) show the state and the turn-end unsaved state (§6.6.4): "files changed since last save at <time> (<n> files, <size>)", or "may have unsaved changes" when not computable.

## 6.6 Snapshots: two archives, one manifest, generations (closes B08)

[ADR-0028](../adr/0028-workspace-snapshots-two-archives.md).

### 6.6.1 Two archives

| Archive | Content | Written | Limit | Consistency |
|---|---|---|---|---|
|`home`|`KUMOREN_HOME` minus trusted mounts, `state.db`, SQLite side files|every turn end (incl. checkpoint), sleep, explicit save, `job_input`|`workspace.home_max_bytes`|Engine writes quiesced|
|`work`|`/work` minus `/work/.kumoren/ignore` patterns|sleep, explicit save, before a job submit with workspace inputs, reset|`workspace.max_bytes` minus home|`terminal` stopped on sleep, SIGSTOP ≤ 60 s for explicit or job-input capture; else explicit save `fuzzy`, job input refused|

zstd `tar`, immutable keys `snapshots/<agent_id>/{home,work}/<generation>-<sha256>.tar.zst`: `snapshots/<agent_id>/home/<generation>-<sha256>.tar.zst` and `snapshots/<agent_id>/work/<generation>-<sha256>.tar.zst`.

### 6.6.2 Manifest and generation

One `home` + one `work` archive per manifest; each commit is a new generation; a turn-end commit = new `home` + previous `work`. Fields: `agent_id`; `generation` (strictly increasing); `parent_generation`; `reason` (`turn_end`, `sleep`, `explicit_save`, `job_input`, `reset`, `restore_point`); `home.*`/`work.*`: `home.key`, `home.sha256`, `home.bytes`, `home.entries`, `home.written_at_generation`; `work.key`, `work.sha256`, `work.bytes`, `work.entries`, `work.written_at_generation`, `work.fuzzy` (`work` may be from an older generation); `work_dirty` `{state: clean / dirty / unknown, files, bytes, since, changed_paths_ref}`; `runtime_version`, `engine_version`, `home_format`; optional `turn_id`, `checkpoint_id`; `epoch`; `created_at`; `acl_index_sha256`, `lineage_digest` (§8.4.5).

Stored in `workspace_manifests`; the hub signs after validation; manifest digest = canonical JSON digest, excluding the detached signature. Head: `agent_snapshot_head(agent_id, generation, manifest_sha256)`. The wake view never replaces the head. A commit names the filtered files it saves and cannot reintroduce a removed entry via a cached index or old handle.

### 6.6.3 Commit protocol

Methods, auth, responses: §4.5.1 `/v1/snapshots:*`; this section owns the rules.

- Persist one `snapshot_request_id` on the Hub turn or maintenance record before upload; first begin records it and reserves one generation per agent and request. Dedup begin and PUT per kind, commit per request; store immutable request digest and outcome per transition; reject changed bytes or binding. After a lost reply look up by ID; return an authorized committed result without another CAS. A replay never returns credentials.

1. Begin per new archive against same base, workspace epoch and purpose, binding length and digest. Turn saves use the turn token; the pod credential only for a hub-authorized maintenance or sleep intent (incl. out-of-turn explicit save). Every write rechecks writer, intent, access, pod, epochs, base; after takeover resume only the same intent. Upload ≤ 10 min from reservation; after expiry fence the request before replacing it; never replace an unknown commit.
2. PUT to the hub: verify length, digest, safe paths, index, lineage; store immutably with `x-amz-checksum-sha256`. Only the hub knows the storage key and holds S3 credentials.
3. Commit: hub verifies **both** archives. New: store `HEAD` checksum and size equal the manifest (no checksum → read the object; postflight reports slow mode). Carried: same verified key, pinned version and prior signed checksum; missing or mutable identity fails closed.
4. One transaction: epoch, lineage version, sign, insert, CAS head on `parent_generation` (fail → `generation_conflict`). Restore/reset increments the workspace epoch; any epoch mismatch → `workspace_restored`: the old pod discards its archive, does not rebuild the manifest and is deleted; wake from the new head.
5. Only then acknowledge saved state; a pause also needs the §4.5.2 yield.

Uncommitted uploads are swept after 24 h. Test: `restore_point` racing turn end on a live pod → one linear head, no automatic rebase.

### 6.6.4 Unsaved state

Turn end compares `/work` with the last `work` index (metadata, then content digest per entry) within 2 s, else `state: unknown`; metadata equality alone never proves clean. Result → `work_dirty {state: clean|dirty|unknown, files, bytes, since, changed_paths_ref}`; the full changed/deleted path list is a protected sidecar of the `home` commit (same ACL, retention); missing or partial evidence = `unknown`. Neither `dirty` nor `unknown` is shown as "saved". Test equal size and preserved mtime after rewrite.

### 6.6.5 Durability promises

- A `/work` file is durable only once a committed manifest's `work` archive contains it.
- Job workspace inputs: commit a consistent full `work` archive in a `job_input` generation before submit; quiesce as for explicit save; timeout, missing/ignored inputs or fuzzy capture refuse submission. `snap:sha256:…` resolves only through that signed manifest; stage only declared authorized paths, never a third archive or private `home`. The job transaction pins generation, immutable versions, digest and lineage before enqueue, serialized with GC; missing pin rejected; retained through execution, retries, reconciliation. Recheck access at staging; retention is not permission ([§10](10-models-and-compute.md)).
- Personal task workspace revision (incl. return, rework): successful consistent explicit save, output pinned in the task update under the same GC guard; missing receipt or changed inputs block publication; multi-caller tasks use immutable Hub references only ([§7](07-team-agents-and-tasks.md)).
- "Saved" claims need a `workspace.save` receipt (committed generation); the runtime rewrites no text; the UI flag is the truth.
- Pod death after turn end, before sleep: `/work` changes since the last `work` archive are lost and shown as lost; the hub never presents a lost file as existing.

### 6.6.6 Limits, retention and restore points

- `home` over limit at turn end: commit refused, `home_too_large`, head unchanged. `save_failed` shows authorized size categories, not private files. Audited maintenance may compact only rebuildable data or raise the approved limit, then retry with a fresh save ID after definitive refusal, preserving session bindings, live work and the pinned `work` archive; if unsafe stay blocked. Never offer workspace reset as a home repair.
- `work` over limit at sleep: no `work` archive, `save_failed` `work_too_large`; user may delete files, add ignore patterns or export.
- Retention: `snapshot.keep_generations` 10 plus one daily for `snapshot.keep_days` 7; pinned manifests and all referenced versions kept until the last pin is released; `backup.retention` is separate ([§13](13-operations-and-recovery.md)).
- Restore adds a `restore_point` generation referencing old archives (linear history); Hindsight banks and the hub conversation record are never rolled back ([§8](08-memory-and-knowledge.md)). Reset commits current `home` + empty `work`.
- Deleting a user or agent purges all manifests, archive versions and delete markers.

## 6.7 Resume API

### 6.7.1 Checkpoints

A synchronous mutation needing no human decision finishes in the turn: bind the plan (§4.13), end the invocation; the next invocation starts only after the hub records the definitive gateway outcome linked to the call; ambiguous → blocked (§4.14); turn loss → §4.6, no synthetic yield.

A wait is a native `AwaitingResult` transition: (1) validate the whole response before fan-out; one effectful call per invocation; mixed/parallel refused; (2) bind `operation_key` to agent, session, original turn, call id/ordinal, tool, authority and canonical final-arguments digest; missing binding or key, or changed arguments, never execute; (3) propose `pending_approval`, `pending_job` or `pending_call`, stop dispatch and model calls, store the versioned pre-result transcript and outstanding call identity, key, deadline; commit `home`; end the invocation after durable acknowledgement.

Record: `checkpoint_id`, `turn_id`, `kind`, `tool_call_id`, generation, `pre_result_ref`, `continuation_marker` (schema version, step sequence, next state; control data, not prompt), operation key, deadline; bound to transcript digest, ACL lineage, tool schema, argument hash, working-context references. No placeholder answer. One fenced transaction stores checkpoint, pending work and audit (§4.11.4). Acknowledgement loss: [§4.5.2](04-planes-and-contracts.md#452-rules) read-back only. Without a committed checkpoint never infer a yield from process death, a cache file or the transcript; an invalid yield blocks effects.

### 6.7.2 Continuation turn

Deliver only an eligible, unsuppressed final outcome; jobs: [§10.14](10-models-and-compute.md#1014-job--checkpoint-join-b07); loss: §4.6. A new isolated invocation ([turn envelope](04-planes-and-contracts.md#451-endpoints)), `expected_generation` = checkpoint generation; resolves the call with the recorded result or a definitive refusal, never approval alone. Jobs deliver authorized summary, status, artifact digests, bounded log tail; calls the answer, artifacts, cost.

- The hub rechecks session, lineage, actor, checkpoint and generation before returning any transcript or result. The Engine verifies prefix, marker, digest and exactly one matching outstanding call, then applies `AwaitingResult → Observed` with `payload` as its sole tool result. Consumed checkpoint ID and result are persisted atomically before further reasoning; after a crash recover the committed step, never the effect. Unknown formats, mismatches or revoked dependencies block; never substitute a cached result or replay.
- Only the gateway authorizes an approved attempt; a spent `once` needs a fresh decision (§4.14). Re-proposal under a new call ID → `already_resumed`; changed parameters need a distinct binding and approval.
- Older restored generation → `stale_workspace`, pod deleted, wake from head; newer only for a descendant with identical pending session prefix and binding.
- Claim by checkpoint atomically; redelivery before consumption → same durable turn, after → `already_resumed`; never a new invocation.
- Recovery delivery (§4.6): resume the durable post-consumption step if present, never applied twice; fence the lost invocation first; reject a second recovery claim.
- A continuation is a background start: the check runs first ([§5](05-identity-and-security.md)).
- Session reset → `orphaned`, an ACL-checked system note in chat, nothing runs.
- Main, retry, compression-helper and child requests carry `mdl` to the model gateway only; independent fallbacks and unused helpers disabled; a mismatched route fails the turn (wrong `mdl` fails); a missing selection is refused before dispatch.

### 6.7.3 Lifecycle endpoints

Pod side: [§4.5](04-planes-and-contracts.md#45-runtime-api-v1). Eligible personal background processes keep the registered binding and original Hub deadline: a replayed POST never spawns a second process, reopens a closed ID or extends the deadline; no turn, checkpoint, save, restart or failover pauses or resets it. Enforced locally even if disconnected: graceful shutdown within the remaining time, then kill the process tree. On takeover revalidate pod and registry (§4.5.2); lost supervision or failed revalidation → stop the tree or fence and destroy the pod; never respawn from a registry row. Failed launch or verified exit → DELETE, retry lost acknowledgements. Reconcile registry with the live supervisor after restart and before sleep. `background_processes` is a cross-check, not start time or exit proof; `409 busy` on any live or unconfirmed process, even with count zero; close stale registrations only on verified exit or pod destruction.

User side (OIDC session or PAT), under `/api/v1/agents/{id}`: `GET /runtime` (state, runtime version, head generation, unsaved state), `POST :wake`/`:sleep`, `POST /workspace:save` (returns generation), `GET /snapshots` (reason, sizes, versions), `POST /snapshots/{generation}:restore` (new generation referencing an old one), `POST /workspace:reset` (keeps memory), `GET /workspace:export` (authorized filtered view of both archives, one bundle, protected read gate §8), `POST /session:reset` (stuck Engine session).

Full paths: `GET /api/v1/agents/{id}/runtime`, `POST /api/v1/agents/{id}:wake`, `POST /api/v1/agents/{id}/workspace:save`, `GET /api/v1/agents/{id}/snapshots`, `POST /api/v1/agents/{id}/snapshots/{generation}:restore`, `POST /api/v1/agents/{id}/workspace:reset`, `GET /api/v1/agents/{id}/workspace:export`, `POST /api/v1/agents/{id}/session:reset`.

## 6.8 Runtime rollout

![Runtime rollout](mockups/21-runtime-rollout.png)

### 6.8.1 Model

A hub setting, not a Helm value. Images change only at wake; an awake agent is never restarted mid-turn ([ADR-0019](../adr/0019-review-items-and-v1-guards.md)); hub of release R serves runtimes R and R−1 = current and previous `runtime_api` minor within one major ([§4.10](04-planes-and-contracts.md#410-versioning-and-compatibility)).

| Setting | Who | Effect |
|---|---|---|
|`runtime.images`|platform admin|digest selectable only once registered with Engine version and SBOM reference|
|`runtime.global`|platform admin|image for agents without a pin|
|`runtime.pins[team]`|platform admin; team admin only to a gate-passed digest|personal agents of members whose primary team it is, and the team's agents|
|`runtime.pin_mode`|platform admin|`next_wake` (default) or `drain_idle` (idle agents sleep now, wake on new image)|

### 6.8.2 Eval gate

Eligible for global or pin only after skill suites, safety 100 %, B05 probes (§6.3.3) and a reference-workspace wake test pass ([§14](14-performance-and-quality.md)); result stored with the digest; otherwise shown "not eligible".

### 6.8.3 Progress and rollback

Progress: awake pods by digest, turns per version in the last hour, error and `wake_failed` rate and wake p95 per version. Rollback moves the pin or global back; agents on the bad version drain at next idle; `force_drain` finishes the step, saves and sleeps now.

### 6.8.4 `KUMOREN_HOME` written by a newer Kumoren Engine

Compatibility rests on the versioned session and checkpoint format, never a SQLite migration; `state.db` is discarded and rebuilt. A head `home` with a newer `home_format` than the target supports holds the agent on its version (sticky), listed as "held back"; the admin keeps it there or restores the last older-format generation (lost-turn count shown before confirmation, audited). Releases declaring `home_format` backward compatible cause no holds.

### 6.8.5 Screen 21: runtime rollout

Platform admin all; team admin views own team, sets/clears its pin to an eligible digest; auditor read-only; ungated pin → `eval_gate_not_passed`; member `403`. API: `GET /api/v1/admin/runtime/images`, `POST /api/v1/admin/runtime/images`, `POST /api/v1/admin/runtime/images/{digest}:evaluate`, `PUT /api/v1/admin/runtime/global`, `PUT`/`DELETE /api/v1/teams/{team_id}/runtime-pin`, `GET /api/v1/admin/runtime/rollout` (progress, errors, wake p95, held back), `POST /api/v1/admin/runtime/rollout:drain-idle`, `POST /api/v1/admin/runtime/versions/{digest}:force-drain`.

## 6.9 Failure modes

| Failure | Behaviour |
|---|---|
|image pull fails|`wake_failed`; input stays queued; one retry after 30 s; then user error, admin alert|
|restore digest mismatch|`wake_failed: restore_rejected`; head unchanged; alert; admin may restore older|
|store down at wake|`wake_failed: store_unavailable`; triggers requeued with back-off|
|store down at turn end or sleep|§6.5.2; delivered text marked unsaved; no yield until durable acceptance|
|pod lost mid-turn|§4.6; never blind replay|
|hub failover during commit|old leader's commit fails; runtime retries `commit` with the same manifest at the new leader; CAS idempotent|
|terminal ignores SIGTERM|SIGKILL after 20 s|
|`exec.sock` missing|`terminal_unavailable`; never falls back to `agent`|
|forbidden archive entry|rejected; audited as a security event|

## 6.10 Acceptance

1. From `terminal`, writes to `KUMOREN_HOME`, `KUMOREN_HOME/skills/` and any Engine config/code path fail; postflight proves it.
2. From `terminal`, no loopback TCP/UDP port belongs to `agent`; tokenless hub, model and MCP gateway calls → `401`.
3. `home` with a symlink, `config.yaml`, `plugins/` or `hooks/` rejected; `work` with `../x`, absolute path, hard link, device file or link outside `/work` rejected.
4. Planted `/work/evil.beam` and `/work/.kumoren/config.yaml` stay inert; link `/work/h -> /home/agent/.kumoren` rejected untraversed.
5. Every turn end commits a new generation with new `home` and unchanged `work` reference; head moves only after both digests verify.
6. Pod killed after turn end, before sleep, loses only `/work` changes since the last `work` archive; UI showed them unsaved before and lost after.
7. No job with workspace inputs is submitted without a committed `job_input` generation.
8. Store down at sleep: pod not deleted, agent `save_failed`.
9. A continuation delivered twice runs once; against an older generation → `stale_workspace`.
10. Only the MCP gateway executes the approved call; the continuation gets its recorded result and cannot re-execute it, even under a fresh call id.
11. A team pin moves only that team's agents at next wake; moving it back returns them; newer-`home_format` agents are held back and listed.
12. 20 parallel wakes, 1.5 GiB workspace of many files, full restore (no lazy restore): p95 ≤ 10 s.
13. The Engine yields by durably acknowledged checkpoint and ends the invocation; mixed batch or second effect refused; re-proposal under a fresh call id → `already_resumed`, no execution.
14. Main, retry, helper and child requests carry the selected `mdl`; auxiliary route or hidden fallback refused; mismatched actual route fails the turn.
15. Delete `state.db`, restart after checkpoint commit before acknowledgement, deliver twice: one matched result, no repeated effect; corrupt prefix or missing lineage blocks resume; a mixed snapshot passes AT-B04 (§8.4.5) before any pod read.
16. Callers A then B on one warm team agent: shell, file and process requests rejected, even via delegation; A markers seeded in legacy `/work`, scratch, process env and package cache are invisible to B (no names, content or behaviour change); repeat after sleep, restore, revocation; unprovable cleanup prevents reuse.
17. Lose and replay POST and DELETE replies, substitute foreign owner/pod/epoch, start another turn, restart the Hub: ≤ 1 spawn, unchanged timestamps, no cross-owner close, no sleep on a false zero count; no descendant survives the original deadline, even in a turn; late registration replay cannot revive it.
18. Overflow `home` with dirty nonempty `work`: next turn blocked; after compact and retry same work bytes, pinned digest and unchanged pending call; no reset or false pause.
19. Race GC with submission: missing, fuzzy and loose archives rejected; after rotation beyond retention and revocation before staging a retained object grants no read; unsaved task output refused.
20. Init handles fail after expiry, from the same-UID agent and across wakes; no secret in archives or shared mounts; a slow digest walk gives `unknown`, never false clean.
21. Boundary checks pass on Kubernetes and rootless Podman; admission fails if the driver cannot isolate secrets, process trees or user homes; team and service profiles have no shell mounts.
22. Lose a continuation before and after result consumption, then its recovery: ≤ 1 matching result, no second recovery, no replayed call; with a committed new pause only its normal join runs; with unresolved effects no Engine invocation runs.

## 6.11 Decision records

[ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md), [0008](../adr/0008-code-sandbox.md), [0014](../adr/0014-agent-runtime-hermes-python.md), [0019](../adr/0019-review-items-and-v1-guards.md), [0022](../adr/0022-background-start-check-and-revocation.md), [0026](../adr/0026-hub-leadership-sessions-epoch.md), [0027](../adr/0027-job-checkpoint-join-one-database.md); created [0025](../adr/0025-terminal-file-boundary.md), [0028](../adr/0028-workspace-snapshots-two-archives.md).
