# 6. Kumoren Engine lifecycle

All containers: all capabilities dropped incl. NET_RAW, no privilege escalation, seccomp `RuntimeDefault`, no bearer on shared loopback. Test under the real restricted profile: packet capture denied, sockets private, no credentials in terminal mounts.

## 6.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table); [Hermes](hermes-probe.md): comparison only.

Invocation steps; after a crash recover from hub records, never replay the last action:

- **Prepare:** verify token, epochs, `mdl`, session, profile; reauthorize prior context and recall via hub; no implied model; model switch applies next turn after policy/capability checks.
- **Reason:** via model gateway with a reservation; unknown tools, malformed arguments, invalid batches rejected before dispatch; broken stream ≠ plan; log route, usage, step, outcome, never chain-of-thought.
- **Act:** check cancel, deadline, budget, ACL, taint, schema; parallel reads only; bind final arguments before the one effect; only the gateway exercises approvals; ambiguous effect never retried.
- **Observe:** full results = protected artifacts outside the prompt; bounded observations keep lineage, taint, call/result pairing; dropping text never deletes audit, resets cost or changes authority; context that cannot fit safely → explicit error, no silent switch.
- **Advance:** completed effect closes the invocation; stop, denial, exhaustion, lost authority override model output.

MCP: one connection per turn credential; close on refresh, revocation, turn end; reconnect with new header; reject stale handles; never share authenticated transports between actors. Code only from the signed release: no hooks, plugins, runtime auto-update, executable skills. Network policy denies direct provider, updater, plugin-catalog egress.

## 6.2 Pod composition

≤ 1 pod per agent; hub-rendered spec, no user-supplied fields.

**Team and service agents** (incl. scheduled, delegated, task turns): no `terminal`, `exec`, socket, writable `/work`. Terminal, code, package install, file tools, background registration, shared writable files refused at profile admission, dispatch and restore, even for old profiles/tokens; no fallback via skill or substitute job (§10 job: fresh storage, declared inputs). Shared inputs = immutable Hub references under current source and audience ACLs. `work` archive empty; legacy shared files never restored, exposed, carried forward.

**Every turn, warm pod too:** Hub binds §8.5 caller context; callers never access Engine storage; fresh invocation, private scratch, nothing inherited (environment, subprocesses, handles, caches, model history); tear down before context switch; revocation invalidates in-memory state and handles; unprovable cleanup or binding → block dispatch, destroy pod, restore a newly checked view. Multi-caller shell only with per-context filesystems, process trees, tmp, caches, credentials, across live turns and restore.

| Container | User | Holds |
|---|---|---|
|`restore` (init): verify, unpack, render, normalize ownership|10001, `fsGroup` 20000|5-min restore handles|
|`agent`: Engine, snapshotter|10001|`KUMOREN_HOME=/home/agent/.kumoren`, pod credential, turn token (memory)|
|`terminal`: `kumoren-exec`, `HOME=/tmp/terminal-home` (0700)|10002|nothing secret|

Fixed:

- `automountServiceAccountToken: false`; per-wake 256-bit pod credential (hub keeps only hash), mounted only in `agent`.
- `shareProcessNamespace: false`: `terminal` cannot see/signal `agent` processes, read `/proc/<pid>/environ` or Engine memory.
- Non-root, `readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`; `runtimeClassName` from values when gVisor/Kata exist ([ADR-0008](../adr/0008-code-sandbox.md)).
- `terminal`: small CPU/memory limit, command timeout 120 s (max 10 minutes); heavier work = job ([§10](10-models-and-compute.md)).
- Whole-pod egress via egress proxy; `agent` probes are `exec`, not HTTP; ≤ 1 effectful call per invocation (§6.7.1).

## 6.3 Agent and terminal boundary (closes B05)

**Rule:** `terminal` is reached only through `kumoren-exec`: a file boundary, no turn token, no listening sockets; the shared network namespace is not the boundary ([ADR-0025](../adr/0025-terminal-file-boundary.md)).

### 6.3.1 What each side may touch

| Path | `agent` | `terminal` |
|---|---|---|
|`KUMOREN_HOME`; `state.db` = disposable cache, never authoritative|rw except trusted mounts|no|
|`KUMOREN_HOME/config.yaml` (ro, rendered by `restore` from hub profile), `skills/` (data, never executed)|yes|no|
|Engine BEAM release: ro, no dynamic loading or distribution listener|yes|no|
|`/work`: repos, files, user package caches (`uv`, `npm`, `cargo`)|data only|rw, personal only|
|`/run/kumoren`|rw|no|
|`/run/kumoren-exec/exec.sock`|client|listens|
|pod credential, turn token|yes|no|

Data only: (1) nothing from `/work` imported, executed, loaded as config or skill; `restore` rejects profiles pointing there; (2) file tools confined to `/work`, no link traversal, never write `KUMOREN_HOME` (only typed session/memory/skill ops, §8); (3) commands only in `terminal`, cwd under `/work`, else `terminal_unavailable`; (4) snapshotter: `O_NOFOLLOW`, never crosses file systems, stores only safe relative links, rejects escaping links unread; (5) `/work` `noexec` in `agent` where supported.

### 6.3.2 Sockets and the shared loopback

`agent` listens on no TCP/UDP port incl. loopback, only dials out; internal Unix sockets in `/run/kumoren`. Exec requests carry a per-wake key: `restore` writes one copy (readable only by uid 10001) in `/run/kumoren`, hands the other to `kumoren-exec` once via a file deleted after reading; key grants nothing at hub. Hub and gateways require pod credential or turn token.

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

Postflight proves `agent` reads the pod credential, `terminal` cannot. No PVCs in v1 ([ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md)); per-agent PVC behind the same snapshot contract: after v1. Lost on sleep: processes, sockets, `/tmp`, runtime-installed system packages.

## 6.5 Wake and sleep

### 6.5.1 Wake triggers and the start sequence

Triggers: web/Mattermost message, chat open (pre-wake), authorized Planner launch (not card creation), eligible continuation, incoming delegated call, explicit `:wake`. Non-live wake = background start: passes the background start check first ([§5](05-identity-and-security.md), ADR-0022); failed or deferred → no pod.

1. Wake slot: `runtime.max_concurrent_wakes` 20, 4 per node.
2. Image: team pin, else global; newer `home` → §6.8.4.
3. Pin head `(G, manifest_sha256)` and wake ID; trusted filter verifies original, builds signed view (§8.4.5). Empty exclusion set still gives no original access; unknown provenance or unavailable authorities never grant access.
4. Create pod: labels `kumoren.dev/agent`, `kumoren.dev/generation=G`, `kumoren.dev/runtime`; epoch annotation; expected wake and manifest bindings.
5. `restore` authenticates each request, verifies view (§6.3.3), unpacks filtered archives, fetches authorized skill data by digest, renders ro `config.yaml` incl. MCP. Handles: 5 min, view only, bound to init identity, agent, wake, pinned generation, view digest, object; expiry, exclusions, authority checked per read; no writes, listing, original access. Secrets never on shared volumes, logs, process arguments (same UID ≠ isolation). Expiry/failure → invalidate all handles, discard partial volumes before a new checked wake. Local indexes rebuilt from admitted records only.
6. [Register](04-planes-and-contracts.md#451-endpoints) in `wake` mode; hub rechecks head, binding, access, exclusions; mismatch → `stale_restore`, destroy pod, rebuild from head.
7. `awake_idle`; long-poll `POST /v1/turns:next`.

Deadline 60 s; p95 ≤ 10 s under 2 GiB ([§14](14-performance-and-quality.md)); sizing assumes full download and unpack of both archives every wake, no dedup or lazy restore.

### 6.5.2 State machine

In `agent_runtime_state`; only the session actor writes; every transition checks the hub epoch.

| State | Meaning | UI |
|---|---|---|
|`asleep`|no pod; head valid|sleeping|
|`waking`|pod requested, restore running|waking|
|`awake_idle`|pod ready, no turn|awake|
|`busy`|turn runs|working|
|`background`|no turn; registered background process in `terminal`|awake (background task)|
|`draining`|no new turns; finishing step|going to sleep|
|`saving`|archives uploading, manifest committing|saving|
|`save_failed`|failed after retries; pod kept|error: unsaved files|
|`wake_failed`|restore or start failed|error|
|`suspended`|owner/principal revoked or agent disabled|suspended|
|`deleted`|removed; purge scheduled|—|

| From | Event [guard] | To | Action |
|---|---|---|---|
|`asleep`|trigger [background check passes; slot free]|`waking`|create pod|
|`asleep`|trigger [check `deferred`]|`asleep`|requeue, back-off|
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
|`busy`, `background`|process exits or deadline|in a turn `busy`; else `background` until last exit, then `awake_idle`|enforce deadline, record exit, notify|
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

No pod deleted before its last manifest commit, except audited admin action, agent deletion, mandatory isolation fencing (§6.2, §6.6.3); unsaved loss reported even then.

### 6.5.3 What the user sees

Home (mockup 02), chat header, agent list (mockup 06) show state and unsaved state (§6.6.4): "files changed since last save at <time> (<n> files, <size>)", else "may have unsaved changes".

## 6.6 Snapshots: two archives, one manifest, generations (closes B08)

[ADR-0028](../adr/0028-workspace-snapshots-two-archives.md).

### 6.6.1 Two archives

| Archive | Content | Written | Limit | Consistency |
|---|---|---|---|---|
|`home`|`KUMOREN_HOME` minus trusted mounts, `state.db`, SQLite side files|every turn end (incl. checkpoint), sleep, explicit save, `job_input`|`workspace.home_max_bytes`|Engine writes quiesced|
|`work`|`/work` minus `/work/.kumoren/ignore` patterns|sleep, explicit save, before job submit with workspace inputs, reset|`workspace.max_bytes` minus home|`terminal` stopped on sleep; SIGSTOP ≤ 60 s for explicit or job-input capture, else explicit save `fuzzy`, job input refused|

zstd `tar`, immutable keys `snapshots/<agent_id>/home/<generation>-<sha256>.tar.zst`, `snapshots/<agent_id>/work/<generation>-<sha256>.tar.zst`.

### 6.6.2 Manifest and generation

Manifest = one `home` + one `work` archive; each commit = new generation; turn-end commit = new `home` + previous `work`. Fields: `agent_id`; `generation` (strictly increasing); `parent_generation`; `reason` (`turn_end`, `sleep`, `explicit_save`, `job_input`, `import`, `reset`, `restore_point`); `home.key`, `home.sha256`, `home.bytes`, `home.entries`, `home.written_at_generation`; `work.*` likewise (`work.key`, `work.sha256`, `work.bytes`, `work.entries`, `work.written_at_generation`) plus `work.fuzzy` (`work` may be older); `work_dirty` `{state: clean / dirty / unknown, files, bytes, since, changed_paths_ref}`; `runtime_version`, `engine_version`, `home_format`; optional `turn_id`, `checkpoint_id`; `epoch`; `created_at`; `acl_index_sha256`, `lineage_digest` (§8.4.5).

In `workspace_manifests`; hub signs after validation; manifest digest = canonical JSON digest excluding the detached signature. Head: `agent_snapshot_head(agent_id, generation, manifest_sha256)`; the wake view never replaces it. A commit names the filtered files it saves; cached index or old handle never reintroduces a removed entry.

### 6.6.3 Commit protocol

Methods, auth, responses: §4.5.1 `/v1/snapshots:*`; rules here.

- Before upload persist one `snapshot_request_id` on the Hub turn or maintenance record; first begin records it, reserves one generation per agent and request. Dedup begin and PUT per kind, commit per request; store immutable request digest and outcome per transition; changed bytes or binding rejected. Lost reply → look up by ID; authorized committed result returned without another CAS; replay never returns credentials.

1. Begin per new archive: same base, workspace epoch, purpose; binds length and digest. Turn saves use the turn token; pod credential only for hub-authorized maintenance or sleep intent (incl. out-of-turn explicit save). Every write rechecks writer, intent, access, pod, epochs, base; after takeover resume only the same intent. Upload ≤ 10 min from reservation; after expiry fence the request before replacing it; never replace an unknown commit.
2. PUT to hub: verify length, digest, safe paths, index, lineage; store immutably with `x-amz-checksum-sha256`. Only the hub knows the storage key and holds S3 credentials.
3. Commit: hub verifies **both** archives. New: store `HEAD` checksum and size = manifest (no checksum → read object; postflight reports slow mode). Carried: same verified key, pinned version, prior signed checksum; missing or mutable identity fails closed.
4. One transaction: epoch, lineage version, sign, insert, CAS head on `parent_generation` (fail → `generation_conflict`). Restore/reset increments workspace epoch; epoch mismatch → `workspace_restored`: old pod discards its archive, never rebuilds the manifest, is deleted; wake from new head.
5. Only then acknowledge saved state; a pause also needs the §4.5.2 yield.

Uncommitted uploads swept after 24 h. Test: `restore_point` racing turn end on a live pod → one linear head, no automatic rebase.

### 6.6.4 Unsaved state

Turn end compares `/work` to the last `work` index (metadata, then per-entry content digest) within 2 s, else `state: unknown`; metadata equality alone never proves clean. Result → `work_dirty`; full changed/deleted path list = protected sidecar of the `home` commit (same ACL, retention); missing/partial evidence = `unknown`. `dirty`/`unknown` never shown as "saved". Test: equal size and preserved mtime after rewrite.

### 6.6.5 Durability promises

- `/work` file durable only once a committed manifest's `work` archive contains it.
- Job workspace inputs: before submit commit a consistent full `work` archive in a `job_input` generation, quiesced as explicit save; timeout, missing/ignored inputs or fuzzy capture refuse submission. `snap:sha256:…` resolves only through that signed manifest; stage only declared authorized paths, never a third archive or private `home`. Job transaction pins generation, immutable versions, digest, lineage before enqueue, serialized with GC; missing pin rejected; retained through execution, retries, reconciliation. Access rechecked at staging; retention ≠ permission ([§10](10-models-and-compute.md)).
- Personal task workspace revision (incl. return, rework): successful consistent explicit save, output pinned in task update under the same GC guard; missing receipt or changed inputs block publication; multi-caller tasks: immutable Hub references only ([§7](07-team-agents-and-tasks.md)).
- "Saved" claims need a `workspace.save` receipt (committed generation); runtime rewrites no text; UI flag is the truth.
- Pod death after turn end, before sleep: `/work` changes since last `work` archive lost, shown lost; hub never presents a lost file as existing.

### 6.6.6 Limits, retention and restore points

- `home` over limit at turn end: commit refused, `home_too_large`, head unchanged; `save_failed` shows authorized size categories, not private files. Audited maintenance may compact only rebuildable data or raise the approved limit, then retry with fresh save ID after definitive refusal, preserving session bindings, live work, pinned `work` archive; unsafe → stay blocked. Never offer workspace reset as home repair.
- `work` over limit at sleep: no `work` archive, `save_failed` `work_too_large`; user may delete files, add ignore patterns, export.
- Retention: `snapshot.keep_generations` 10 + one daily for `snapshot.keep_days` 7; pinned manifests and referenced versions kept until last pin released; `backup.retention` separate ([§13](13-operations-and-recovery.md)).
- Restore adds a `restore_point` generation referencing old archives (linear history); Hindsight banks and hub conversation record never rolled back ([§8](08-memory-and-knowledge.md)). Reset commits current `home` + empty `work`.
- User or agent deletion purges all manifests, archive versions, delete markers.

## 6.7 Resume API

### 6.7.1 Checkpoints

Synchronous mutation needing no human decision finishes in the turn: bind plan (§4.13), end invocation; next invocation starts only after hub records the definitive gateway outcome linked to the call; ambiguous → blocked (§4.14); turn loss → §4.6, no synthetic yield.

Wait = native `AwaitingResult` transition: (1) validate whole response before fan-out; one effectful call per invocation; mixed/parallel refused; (2) bind `operation_key` to agent, session, original turn, call id/ordinal, tool, authority, canonical final-arguments digest; missing binding/key or changed arguments never execute; (3) propose `pending_approval`, `pending_job` or `pending_call`; stop dispatch and model calls; store versioned pre-result transcript, outstanding call identity, key, deadline; commit `home`; end invocation after durable acknowledgement.

Record: `checkpoint_id`, `turn_id`, `kind`, `tool_call_id`, generation, `pre_result_ref`, `continuation_marker` (schema version, step sequence, next state; control data, not prompt), operation key, deadline; bound to transcript digest, ACL lineage, tool schema, argument hash, working-context references. No placeholder answer. One fenced transaction: checkpoint, pending work, audit (§4.11.4). Acknowledgement loss: [§4.5.2](04-planes-and-contracts.md#452-rules) read-back only. No committed checkpoint → never infer a yield from process death, cache file or transcript; invalid yield blocks effects.

### 6.7.2 Continuation turn

Deliver only an eligible, unsuppressed final outcome; jobs: [§10.14](10-models-and-compute.md#1014-job--checkpoint-join-b07); loss: §4.6. New isolated invocation ([turn envelope](04-planes-and-contracts.md#451-endpoints)), `expected_generation` = checkpoint generation; resolves the call with recorded result or definitive refusal, never approval alone. Jobs deliver authorized summary, status, artifact digests, bounded log tail; calls: answer, artifacts, cost.

- Hub rechecks session, lineage, actor, checkpoint, generation before returning transcript or result. Engine verifies prefix, marker, digest, exactly one matching outstanding call, then applies `AwaitingResult → Observed` with `payload` as sole tool result. Consumed checkpoint ID and result persisted atomically before further reasoning; after crash recover the committed step, never the effect. Unknown formats, mismatches, revoked dependencies block; never substitute cached result or replay.
- Only the gateway authorizes an approved attempt; spent `once` needs a fresh decision (§4.14). Re-proposal under new call ID → `already_resumed`; changed parameters need distinct binding and approval.
- Older restored generation → `stale_workspace`, pod deleted, wake from head; newer only for a descendant with identical pending session prefix and binding.
- Claim by checkpoint atomically; redelivery before consumption → same durable turn, after → `already_resumed`; never a new invocation.
- Recovery delivery (§4.6): resume durable post-consumption step if present, never applied twice; fence lost invocation first; second recovery claim rejected.
- Continuation = background start: check runs first ([§5](05-identity-and-security.md)).
- Session reset → `orphaned`, ACL-checked system note in chat, nothing runs.
- Main, retry, compression-helper, child requests carry `mdl`, to the model gateway only; independent fallbacks, unused helpers disabled; wrong `mdl` route fails the turn; missing selection refused before dispatch.

### 6.7.3 Lifecycle endpoints

Pod side: [§4.5](04-planes-and-contracts.md#45-runtime-api-v1). Eligible personal background processes:

- Keep registered binding and original Hub deadline; replayed POST never spawns a second process, reopens a closed ID or extends the deadline; no turn, checkpoint, save, restart, failover pauses or resets it.
- Deadline enforced locally even if disconnected: graceful shutdown within remaining time, then kill process tree.
- Takeover: revalidate pod and registry (§4.5.2); lost supervision or failed revalidation → stop tree, or fence and destroy pod; never respawn from a registry row.
- Failed launch or verified exit → DELETE; retry lost acknowledgements. Reconcile registry with live supervisor after restart and before sleep.
- `background_processes` = cross-check, not start time or exit proof; `409 busy` on any live/unconfirmed process, even count zero; stale registrations closed only on verified exit or pod destruction.

User side (OIDC session or PAT), under `/api/v1/agents/{id}`:

- `GET /api/v1/agents/{id}/runtime`: state, runtime version, head generation, unsaved state.
- `POST /api/v1/agents/{id}:wake`, `POST /api/v1/agents/{id}:sleep`.
- `POST /api/v1/agents/{id}/workspace:save` → generation.
- `GET /api/v1/agents/{id}/snapshots`: reason, sizes, versions.
- `POST /api/v1/agents/{id}/snapshots/{generation}:restore`: new generation referencing old.
- `POST /api/v1/agents/{id}/workspace:reset`: keeps memory.
- `GET /api/v1/agents/{id}/workspace:export`: authorized filtered view of both archives, one bundle, protected read gate (§8).
- `POST /api/v1/agents/{id}/session:reset`: stuck Engine session.

## 6.8 Runtime rollout

![Runtime rollout](mockups/21-runtime-rollout.png)

### 6.8.1 Model

Hub setting, not Helm value. Images change only at wake; awake agent never restarted mid-turn ([ADR-0019](../adr/0019-review-items-and-v1-guards.md)); hub of release R serves runtimes R and R−1 = current and previous `runtime_api` minor within one major ([§4.10](04-planes-and-contracts.md#410-versioning-and-compatibility)).

| Setting | Who | Effect |
|---|---|---|
|`runtime.images`|platform admin|digest selectable only once registered with Engine version and SBOM reference|
|`runtime.global`|platform admin|image for agents without pin|
|`runtime.pins[team]`|platform admin; team admin only to a gate-passed digest|personal agents of members with this primary team, and the team's agents|
|`runtime.pin_mode`|platform admin|`next_wake` (default) or `drain_idle` (idle agents sleep now, wake on new image)|

### 6.8.2 Eval gate

Eligible for global or pin only after skill suites, safety 100 %, B05 probes (§6.3.3) and reference-workspace wake test pass ([§14](14-performance-and-quality.md)); result stored with digest; else shown "not eligible".

### 6.8.3 Progress and rollback

Progress: awake pods by digest, turns per version in last hour, error and `wake_failed` rate, wake p95 per version. Rollback moves pin or global back; agents on bad version drain at next idle; `force_drain` finishes step, saves, sleeps now.

### 6.8.4 `KUMOREN_HOME` written by a newer Kumoren Engine

Compatibility = versioned session and checkpoint format, never SQLite migration; `state.db` discarded and rebuilt. Head `home` with `home_format` newer than target supports → agent held on its version (sticky), listed "held back"; admin keeps it or restores last older-format generation (lost-turn count shown before confirmation, audited). Releases declaring `home_format` backward compatible cause no holds.

### 6.8.5 Screen 21: runtime rollout

Platform admin: all; team admin: own team, sets/clears its pin to an eligible digest; auditor read-only; ungated pin → `eval_gate_not_passed`; member `403`. API: `GET /api/v1/admin/runtime/images`, `POST /api/v1/admin/runtime/images`, `POST /api/v1/admin/runtime/images/{digest}:evaluate`, `PUT /api/v1/admin/runtime/global`, `PUT`/`DELETE /api/v1/teams/{team_id}/runtime-pin`, `GET /api/v1/admin/runtime/rollout` (progress, errors, wake p95, held back), `POST /api/v1/admin/runtime/rollout:drain-idle`, `POST /api/v1/admin/runtime/versions/{digest}:force-drain`.

## 6.9 Failure modes

| Failure | Behaviour |
|---|---|
|image pull fails|`wake_failed`; input stays queued; one retry after 30 s; then user error, admin alert|
|restore digest mismatch|`wake_failed: restore_rejected`; head unchanged; alert; admin may restore older|
|store down at wake|`wake_failed: store_unavailable`; triggers requeued with back-off|
|store down at turn end or sleep|§6.5.2; delivered text marked unsaved; no yield until durable acceptance|
|pod lost mid-turn|§4.6; never blind replay|
|hub failover during commit|old leader's commit fails; runtime retries `commit` with same manifest at new leader; CAS idempotent|
|terminal ignores SIGTERM|SIGKILL after 20 s|
|`exec.sock` missing|`terminal_unavailable`; never falls back to `agent`|
|forbidden archive entry|rejected; audited as security event|

## 6.10 Acceptance

1. `terminal` writes to `KUMOREN_HOME`, `KUMOREN_HOME/skills/`, any Engine config/code path fail (postflight).
2. No loopback TCP/UDP port seen from `terminal` belongs to `agent`; tokenless hub, model, MCP gateway calls → `401`.
3. Rejected: `home` with symlink, `config.yaml`, `plugins/`, `hooks/`; `work` with `../x`, absolute path, hard link, device file, link outside `/work`.
4. Planted `/work/evil.beam`, `/work/.kumoren/config.yaml` inert; `/work/h -> /home/agent/.kumoren` rejected untraversed.
5. Each turn end: new generation, new `home`, unchanged `work` reference; head moves only after both digests verify.
6. Pod killed after turn end, before sleep: only `/work` changes since last `work` archive lost; UI showed them unsaved, then lost.
7. No workspace-input job submitted without committed `job_input` generation.
8. Store down at sleep: pod kept, `save_failed`.
9. Continuation delivered twice runs once; older generation → `stale_workspace`.
10. Only the MCP gateway executes the approved call; continuation gets the recorded result, cannot re-execute, even under fresh call id.
11. Team pin moves only that team's agents at next wake; moving back returns them; newer-`home_format` agents held back, listed.
12. 20 parallel wakes, 1.5 GiB workspace of many files, full restore (no lazy restore): p95 ≤ 10 s.
13. Yield = durably acknowledged checkpoint, invocation ends; mixed batch or second effect refused; fresh-call-id re-proposal → `already_resumed`, no execution.
14. Main, retry, helper, child requests carry selected `mdl`; auxiliary route or hidden fallback refused; mismatched actual route fails the turn.
15. Delete `state.db`, restart after checkpoint commit before acknowledgement, deliver twice: one matched result, no repeated effect; corrupt prefix or missing lineage blocks resume; mixed snapshot passes AT-B04 (§8.4.5) before any pod read.
16. Callers A then B on one warm team agent: shell, file, process requests rejected, even via delegation; A markers in legacy `/work`, scratch, process env, package cache invisible to B (names, content, behaviour); repeat after sleep, restore, revocation; unprovable cleanup prevents reuse.
17. Lose/replay POST and DELETE replies, foreign owner/pod/epoch, another turn, Hub restart: ≤ 1 spawn, unchanged timestamps, no cross-owner close, no sleep on false zero count; no descendant outlives original deadline, even in a turn; late registration replay cannot revive it.
18. Overflow `home` with dirty nonempty `work`: next turn blocked; after compact and retry: same work bytes, pinned digest, unchanged pending call; no reset, no false pause.
19. Race GC with submission: missing, fuzzy, loose archives rejected; after rotation beyond retention and revocation before staging, retained object grants no read; unsaved task output refused.
20. Init handles fail after expiry, from same-UID agent, across wakes; no secret in archives or shared mounts; slow digest walk → `unknown`, never false clean.
21. Boundary checks pass on Kubernetes and rootless Podman; admission fails if driver cannot isolate secrets, process trees, user homes; team/service profiles have no shell mounts.
22. Lose a continuation before and after result consumption, then its recovery: ≤ 1 matching result, no second recovery, no replayed call; committed new pause → only its normal join; unresolved effects → no Engine invocation.

## 6.11 Decision records

[ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md), [0008](../adr/0008-code-sandbox.md), [0014](../adr/0014-agent-runtime-hermes-python.md), [0019](../adr/0019-review-items-and-v1-guards.md), [0022](../adr/0022-background-start-check-and-revocation.md), [0026](../adr/0026-hub-leadership-sessions-epoch.md), [0027](../adr/0027-job-checkpoint-join-one-database.md); created [0025](../adr/0025-terminal-file-boundary.md), [0028](../adr/0028-workspace-snapshots-two-archives.md).
