# 6. Kumoren Engine lifecycle

**Purpose.** This chapter specifies how an agent pod comes to life, how it wakes and sleeps, what
the `agent` and `terminal` containers may see and write, which volumes exist, how the workspace
is saved as two archives under one manifest, how a paused turn is resumed after a wake, and how a
new Kumoren Engine runtime image reaches agents. It closes review blockers **B05** (the terminal boundary
at file level) and **B08** (two different durability guarantees for the workspace). Everything
here is binding for the Engine, the hub's pod driver and the installer's postflight
checks.

Drop all Linux capabilities including NET_RAW in all containers, forbid privilege escalation
and use the runtime default seccomp profile. No bearer travels on shared loopback. Test packet
capture denial, private socket isolation and absence of credentials in terminal mounts under
the actual restricted profile.

## 6.1 Building blocks and provenance

| Building block | Provenance | What we take / write |
|---|---|---|
| Kumoren Engine | own, Gleam on BEAM/OTP with [gleam_otp](https://hexdocs.pm/gleam_otp/) | the sole v1 loop, including turn intake, step validation, terminal client, snapshot and native resume |
| Historical functional reference | [Hermes Agent](https://github.com/NousResearch/hermes-agent), [historical probe](hermes-probe.md) | comparison only; no runtime dependency, adapter, fork or second engine |
| `kumoren-exec` (command server in the `terminal` container) | own, no reference | a small process that runs commands sent by the terminal backend over a Unix socket |
| Sleep / wake of per-user servers | idea — https://github.com/jupyterhub/jupyterhub (idle culler, spawner) and https://github.com/coder/coder (autostop, template versions) | the model of a per-user server that is stopped when idle and restarted from durable state; our code |
| "Restart only when idle" | idea — https://github.com/TelegramMessenger/Dictator | configuration and runtime changes applied only between turns; our code |
| Kubernetes Pods, `emptyDir`, projected service-account tokens | adopt — https://kubernetes.io/docs/concepts/workloads/pods/ | used through the hub's namespace-scoped Role; no CRDs |
| zstd archives | adopt — https://github.com/facebook/zstd | compression of both workspace archives |
| S3 API object store | adopt — https://docs.aws.amazon.com/AmazonS3/latest/API/Welcome.html | immutable archive objects, hub-only access, SHA-256 checksums |

The pod driver, the snapshot manifest, the generation counter, the resume contract and the
rollout pin are **own, no reference**. Rejected platforms and their comparison are in
[references.md](../references.md); they are not repeated here.

**Native ReAct loop.** Each invocation is a supervised Gleam process with a versioned state
machine. A crash starts recovery from hub records, not a supervisor replay of the last action.
The model chooses the strategy, next tool, working set and when to answer. The Engine enforces
protocol and limits, not a fixed planner. The hub owns immutable audit, permissions, budgets,
approvals, checkpoint state and the operation ledger.

1. **Prepare.** Decode the turn into typed input or continuation. Verify token, epochs, selected
   `mdl`, session and profile. Reauthorize prior context and requested recall through the hub.
   Separate immutable policy and user input from quoted, provenance-tagged observations. No model
   is implied. A requested switch applies at the next turn, after policy and capability checks.
2. **Reason.** Send the selected working context through the model gateway with a reservation.
   Treat streaming deltas as incomplete; decode the complete response into an answer or a tool
   plan. Reject unknown tools, malformed arguments and invalid batches before any dispatch. Log
   route, usage, step and outcome, not private chain-of-thought. A broken stream is not a plan.
3. **Act.** Check cancellation, deadline, remaining budget, current ACL, taint and tool schema.
   Reads can run together within limits; correlate results by call ID. For a single effectful
   proposal bind the final arguments and operation before handing off. If waiting is required,
   yield as in §6.7. Only the gateway can exercise an approval. Never retry an ambiguous effect
   from this loop. Local file and terminal operations stay inside §6.3.
4. **Observe.** Keep full results outside the prompt as protected, versioned artifacts. Return a
   bounded observation, status, digest and opaque reference. The model may page, select, summarize
   or omit observations for its next request. Preserve source lineage, taint and call/result
   pairing through compaction. Dropping text never deletes audit, resets cost or changes authority.
   If the context cannot fit safely, stop with an explicit error rather than silently switching.
5. **Advance.** Commit step events in sequence. Continue reasoning within the same turn for reads;
   a completed effect closes its invocation, and any further reasoning starts from its recorded
   result. A final answer ends the turn after usage settlement and snapshot handling. Stop, denial,
   exhaustion or loss of authority cannot be overridden by model output.

Use one MCP connection per turn credential. Close it on refresh, revocation or turn end; reconnect
with the new header and reject stale handles. Never share authenticated transports between actors.
Only the signed release supplies code. No third-party hooks, plugins, runtime auto-update or
executable skills. Network policy denies direct provider, updater and plugin catalog egress.

## 6.2 Pod composition

Every personal, team and service agent has at most one agent pod at a time. The pod is created
by the hub's pod driver (executor-independent: in single-node mode the same layout is two
containers created through the local container engine). The pod spec is rendered by the hub;
no user, team admin or agent can supply pod-spec fields.

**Multi-caller override (applies to every table below).** Team shell is disabled in v1. Apply
this to every team and service agent, including scheduled, delegated and task turns. Omit
`terminal`, `exec`, its socket and writable `/work` mounts. Reject terminal, arbitrary code,
package installation, local file tools, background registration and shared writable files at
profile admission, tool dispatch and restore, even if an old profile or token asks for them.
No fallback through a skill or substitute job. A separately authorized §10 job uses fresh
storage and declared inputs. Shared inputs are immutable Hub references read under current
source and audience ACLs. Keep the two-archive protocol with an empty `work` archive; never
restore, expose or carry forward legacy shared files. The terminal layout and its tests below
apply to eligible personal agents only; test the omissions separately.

On **every** turn, even on a warm pod, the Hub binds the §8.5 caller context to the invocation
and its filtered records. Never give callers direct access to private Engine storage. Use a
fresh invocation with private scratch and no inherited environment changes, subprocesses,
handles, caches or model history. Tear down before switching contexts. On revocation invalidate
in-memory state and handles; if cleanup or context binding cannot be proved, block dispatch,
destroy the pod and restore a newly checked view. Serial turns alone do not isolate callers.
Do not enable multi-caller shell without separate per-context filesystems, process trees, tmp,
caches and credentials across both live turns and restore.

| Container | Image | Runs | User | Holds |
|---|---|---|---|---|
| `restore` (init) | runtime image | downloads and verifies only the signed filtered view, unpacks it, renders the profile and normalizes ownership before the agent start | uid 10001, `fsGroup` 20000; same numeric user as `agent`, no extra privilege | scoped restore handles for one generation, valid 5 minutes |
| `agent` | runtime image (Kumoren Engine) | the Kumoren Engine reasoning loop, file tools, Memory API client, snapshotter | uid 10001 | pod credential, turn token (in memory only) |
| `terminal` | terminal image (shell, `git`, language toolchains, `kumoren-exec`) | light commands sent by the terminal backend | uid 10002 | nothing secret |

Give personal `terminal` a private `HOME=/tmp/terminal-home` (0700), never the Engine home.
Install user packages there; only explicitly chosen data caches under `/work` can persist.

Fixed properties of the pod spec:

- `automountServiceAccountToken: false` for the pod. The pod credential (see 6.4 and
  [chapter 4](04-planes-and-contracts.md#45-runtime-api-v1)) is a 256-bit random secret generated
  by the hub for one wake, stored by the hub only as a hash, and mounted **only** into `agent`.
- `shareProcessNamespace: false`. The `terminal` container cannot see or signal processes of
  `agent`, and cannot read `/proc/<pid>/environ` or memory of the Kumoren Engine process.
- Both containers: non-root, `readOnlyRootFilesystem: true`, all capabilities dropped,
  `allowPrivilegeEscalation: false`, seccomp `RuntimeDefault`, `runtimeClassName` from values
  when the cluster provides gVisor or Kata ([ADR-0008](../adr/0008-code-sandbox.md)).
- The `terminal` container has a small CPU and memory limit and every command has a timeout
  (default 120 s, maximum 10 minutes). Longer or heavier work is a job
  ([chapter 10](10-models-and-compute.md)).
- Egress of the whole pod goes through the egress proxy. Containers of one pod share a network
  namespace in Kubernetes, so the network is **not** the boundary between `agent` and
  `terminal`; authentication and the absence of listening sockets are (6.3).
- Liveness and readiness of `agent` are `exec` probes, not HTTP probes, because `agent` must not
  listen on any TCP port.
- Native Engine transitions gate each step. At most one effectful call is
  permitted per invocation, and a mixed or parallel batch is refused before any dispatch.

## 6.3 Agent and terminal boundary (closes B05)

The `terminal` container executes text produced by a model that may have read untrusted input.
It must be treated as hostile to the `agent` container. The boundary is defined at file,
process and socket level; [ADR-0025](../adr/0025-terminal-file-boundary.md) records the decision.

### 6.3.1 What each side may touch

| Path / object | `agent` | `terminal` | Why |
|---|---|---|---|
| `KUMOREN_HOME=/home/agent/.kumoren` | read-write except trusted mounts | **not mounted** | private versioned sessions, `MEMORY.md`, `USER.md`; `state.db` is a disposable local SQLite cache, never authoritative |
| `KUMOREN_HOME/config.yaml` | **read-only**, rendered by `restore` from the trusted hub profile | not mounted | no writable configuration sources |
| `KUMOREN_HOME/skills/` | validated data only | not mounted | `SKILL.md` and resources are never executed, imported or used as configuration |
| Engine BEAM release | read-only image | not visible | no writable code path, dynamic extension loading or distribution listener |
| `/work` (the rest of the workspace) | read-write **as data only** | read-write | personal agent only: container-shared data: repositories, files, user-space package caches (`uv`, `npm`, `cargo`) |
| `/run/kumoren` (runtime IPC sockets) | read-write | not mounted | internal sockets of the Engine |
| `/run/kumoren-exec/exec.sock` | connects as client | owns and listens | the only channel between the two containers |
| pod credential, turn token | yes | no | the terminal cannot call the hub, the model gateway or the MCP gateway |

"Data only" is a set of rules the `agent` side must follow for `/work`:

1. The Engine never imports, sources, executes or loads configuration or skills from `/work`.
   `restore` rejects any profile that points there.
2. Engine file tools (read, write, patch, search) run in `agent`, confined to `/work` with
   no traversal through links. They cannot write `KUMOREN_HOME`; only typed session, memory
   and skill operations can change private data under chapter 8's restrictions.
3. Permitted personal-agent commands (`terminal`, code execution, `git`, package managers) always run in the `terminal`
   container with working directory under `/work`. There is no fallback to running a command
   in `agent`: if `exec.sock` is unavailable, the tool call fails with `terminal_unavailable`.
4. The snapshotter in `agent` opens files in `/work` without following symbolic links
   (`O_NOFOLLOW`), never crosses file-system boundaries and stores only safe relative links.
   Reject links escaping `/work` without reading their targets.
5. Where the container runtime supports it, `/work` is mounted `noexec` in `agent`. This is
   hardening, not the boundary.

### 6.3.2 Sockets and the shared loopback

- The `agent` container listens on **no** TCP or UDP port, including loopback. The Engine
  dials out to the hub. Browser and messenger endpoints exist only in the hub.
- Internal sockets of the Engine are Unix sockets in `/run/kumoren`, a volume that is not
  mounted in `terminal`.
- `kumoren-exec` listens on `exec.sock` in the `exec` volume. The terminal backend connects to
  it; every request carries a per-wake random exec key. `restore` writes one copy readable only by
  uid 10001 (in `/run/kumoren`) and hands the other to `kumoren-exec` once at start through a file
  that `kumoren-exec` deletes after reading. The key proves to `kumoren-exec` that the caller is
  the agent; it grants nothing on the hub side, so its presence in the terminal is harmless.
- From the `terminal` container the hub, the model gateway and the MCP gateway are reachable at
  network level (same pod IP), but every one of them requires the pod credential or a turn
  token, which the terminal never holds.

### 6.3.3 Checks

| Check | When | Pass condition |
|---|---|---|
| Manifest check | every restore | hub verifies signed source and both originals; init verifies signed view, expected agent/wake/source generation and digest, filtered archive sizes and digests (§8.4.5) |
| Unpack check | every restore | no absolute paths, no `..` components, no hard links, no device or FIFO files, no setuid/setgid bits; `home` archive has **no** symbolic links at all; `work` archive symbolic links are relative and resolve inside `/work`; ownership normalised to uid 10001 (home) and 10001:20000 group-writable (work); a link created after restore is opened with `openat2` + `RESOLVE_BENEATH`, never `O_NOFOLLOW` alone, and refused if it escapes |
| Trusted parts check | every restore | `config.yaml`, `plugins/`, `hooks/`, `state.db` and its journals absent from the `home` archive; if present the archive is rejected |
| Permission check | postflight and every wake (sampled 1 %) | from `terminal`: writing to `KUMOREN_HOME/skills/` fails; `KUMOREN_HOME` absent; `/run/kumoren` absent; `/proc` shows only terminal processes |
| Loopback check | postflight probe pod and every runtime release eval | from `terminal`: connecting to every TCP port 1–65535 on `127.0.0.1` and `::1` finds nothing owned by `agent` |
| Credential check | postflight probe pod | from `terminal`: calls to `POST /v1/turns:next`, the model gateway and the MCP gateway without a token return `401` |

A failed restore check is a wake failure (`restore_rejected`), never a silent repair. A failed
postflight check blocks enabling agents at install or upgrade ([chapter 12](12-installation.md)).

## 6.4 Volumes

| Volume | Kind | Size limit | `agent` mount | `terminal` mount | Persisted in |
|---|---|---|---|---|---|
| `home` | `emptyDir` | `workspace.home_max_bytes` (default 512 MiB) | `KUMOREN_HOME`, read-write | none | `home` archive |
| `profile` | `emptyDir`, written by `restore` | 16 MiB | sub-path mount over `KUMOREN_HOME/config.yaml`, read-only | none | not persisted; rendered at every wake from the hub profile |
| `work` | `emptyDir` | `workspace.max_bytes` (default 5 GiB) minus home | `/work`, read-write | `/work`, read-write | `work` archive (empty for team/service; no live mount) |
| `exec` | `emptyDir`, memory | 1 MiB | `/run/kumoren-exec` | `/run/kumoren-exec` | no |
| `run` | `emptyDir`, memory | 8 MiB | `/run/kumoren` | none | no |
| `tmp-agent`, `tmp-terminal` | `emptyDir` | 256 MiB each | `/tmp` of its container | `/tmp` of its container | no |
| `pod-credential` | Secret created by the hub for this wake (256-bit random, valid for one wake), read-only Secret volume mode 0440, root:20000 via pod fsGroup; mount only in agent, never terminal or restore; postflight must prove agent read and terminal denial | — | `/var/run/kumoren/token` | none | no; deleted with the pod |
| `restore-auth` | read-only, per-wake Secret mounted only in init at `/run/restore-auth` | — | none | none | never archived; revoke on init completion or failure |
| `ca-bundle` | ConfigMap | — | read-only, added to the system trust store | read-only, added | no |

Per-user persistent volumes are not used in v1 ([ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md));
a PVC per agent remains an option behind the same snapshot contract for teams with very large
workspaces, after v1. Anything outside `KUMOREN_HOME` and `/work` is lost on sleep: running
processes, open sockets, `/tmp`, system packages installed at runtime (system packages belong in
the image).

## 6.5 Wake and sleep

### 6.5.1 Wake triggers and the start sequence

An agent wakes on: a message from the web UI or Mattermost; the user opening a chat (pre-wake);
an authorized Planner launch (not card creation); an eligible continuation after a job or approval; an incoming delegated call
([chapter 7](07-team-agents-and-tasks.md)); an explicit `:wake` from the UI or API. Every wake
that is not caused by a live interactive request is a **background start** and first passes the
background start check (IdP status and groups of the principal on whose behalf the agent acts,
[chapter 5](05-identity-and-security.md), ADR-0022). A failed or deferred check means the pod is
not created.

Start sequence:

1. The session actor of the agent takes a **wake slot** (global cap `runtime.max_concurrent_wakes`,
   default 20, and a per-node cap of 4) so a morning burst does not stampede the object store.
2. The hub resolves the runtime image: the team pin if the agent's team has one, else the
   global image; for an agent whose `home` was last written by a newer Kumoren Engine see 6.8.4.
3. The hub pins the head `(G, manifest_sha256)` and wake ID. Before creating the pod its trusted
   filter verifies the original and constructs the signed filtered view (§8.4.5). Even an empty
   exclusion set gives no access to the original. Five-minute authenticated hub handles address
   only the view. Unknown provenance or unavailable authorities never grant access.
4. Create the pod with labels `kumoren.dev/agent`, `kumoren.dev/generation=G`,
   `kumoren.dev/runtime`, the epoch annotation and trusted expected wake and manifest bindings.
5. `restore` authenticates each request, verifies the view (§6.3.3), unpacks only the filtered
   archives, fetches authorized skill data by digest and renders read-only `config.yaml` including
   MCP settings. Bind each restore handle to the init identity, agent, wake, pinned generation,
   view digest and specific object; check expiry, exclusions and current authority on every read.
   Keep secrets off shared volumes, logs and process arguments; same UID is not isolation. Deny
   writes, listing and original access. On expiry or failure invalidate all handles and discard
   partial volumes before a new checked wake. Rebuild local indexes from admitted records only.
6. The Engine [registers](04-planes-and-contracts.md#451-endpoints) in `wake` mode, using only
   the returned protocol and negotiated capabilities. The hub
   verifies head, binding, current access and exclusions again; the response confirms that same
   view. On mismatch reject with `stale_restore`, destroy the pod and rebuild from the current head.
7. The agent becomes `awake_idle` and long-polls `POST /v1/turns:next`.

Wake deadline: 60 s hard. Target: p95 ≤ 10 s for workspaces under 2 GiB
([chapter 14](14-performance-and-quality.md) owns the measurement). Sizing in v1 assumes **full
download and unpack of both filtered archives at every wake**; no deduplication and no lazy restore are
counted.

### 6.5.2 State machine

Agent states as stored by the hub (`agent_runtime_state`) and shown in the UI:

| State | Meaning | Shown to user as |
|---|---|---|
| `asleep` | no pod; head pointer valid | sleeping |
| `waking` | pod requested, restore running | waking |
| `awake_idle` | pod ready, no turn | awake |
| `busy` | a turn runs | working |
| `background` | no turn, but a process in `terminal` registered as background | awake (background task) |
| `draining` | no new turns; finishing the current step | going to sleep |
| `saving` | archives uploading, manifest being committed | saving |
| `save_failed` | upload or commit failed after retries; pod kept | error: unsaved files |
| `wake_failed` | restore or start failed | error |
| `suspended` | owner revoked, agent disabled, or principal revoked | suspended |
| `deleted` | agent removed; purge scheduled | — |

Transitions (the session actor is the only writer; every transition checks the hub epoch):

| From | Event | Guard | To | Action |
|---|---|---|---|---|
| `asleep` | wake trigger | background start check passes (if background); wake slot free | `waking` | create pod |
| `asleep` | wake trigger | background check `deferred` (IdP timeout) | `asleep` | requeue trigger with back-off |
| `asleep` | wake trigger | principal revoked or owner missing | `suspended` | cancel trigger, revoke offline grants |
| `waking` | `pods:register` with current generation | — | `awake_idle` | release wake slot |
| `waking` | restore check failed, deadline 60 s, image pull error | — | `wake_failed` | delete pod, keep head pointer, record reason |
| `wake_failed` | retry (automatic once after 30 s, then manual) | — | `waking` | create pod |
| `awake_idle` | turn dispatched | — | `busy` | — |
| `busy` | turn end (`final`, `error`, or checkpoint) | `home` committed and finish or sealed pause confirmed | `background` if processes remain, else `awake_idle` | publish generation; retain original timers |
| `busy` | turn-end save fails | transient, attempts remain | `busy` | freeze dispatch; retry this save only (§4.15) |
| `busy` | turn-end save fails | third failure or size limit | `save_failed` | keep pod and timers, block turns and yield; mark unsaved, alert; use sleep retry window for transient errors |
| `busy` | cancel | — | `busy` until step boundary | stop turn and its processes; apply turn-end rule |
| `busy` | background registration accepted | eligible personal agent | `busy` | arm per-process deadline before spawn |
| `background` or `busy` | process exits or reaches deadline | — | stay `busy` during a turn; otherwise `background` until last exit, then `awake_idle` | enforce deadline, record exit and notify |
| `background` | turn dispatched | — | `busy` | background timers continue |
| `awake_idle` | idle for `runtime.idle_timeout` (default 12 min; range 10–15) and no open chat activity | — | `draining` | — |
| `awake_idle`, `background` | runtime image change applies to this agent and agent idle | — | `draining` | 6.8 |
| any awake state | node drain, SIGTERM, admin `:sleep` | — | `draining` | — |
| `draining` | current step finished; terminal processes stopped (SIGTERM, 20 s, SIGKILL) | — | `saving` | build both archives |
| `saving` | manifest committed | `:sleep-ready` accepted under §4.5.2 | `asleep` | delete pod |
| `saving` | `:sleep-ready` returns `busy` | unresolved processes | `draining` | reconcile before retry; invalidate the save if files changed |
| `saving` | three transient failures or definitive size refusal | — | `save_failed` | keep pod; alert; for transient errors retry every 5 min up to `snapshot.retry_window` (30 min) |
| `save_failed` | sleep commit succeeds | `:sleep-ready` accepted | `asleep` | delete pod |
| `save_failed` | turn-end save succeeds | same live assignment or authorized maintenance save | `background` if processes remain, else `awake_idle` | publish head; only a live assignment can complete its pending yield (§4.5.2); never revive a lost turn |
| `save_failed` | retry window over | — | `save_failed` | pod kept; admin decides: retry, export from pod, or force delete (explicit data loss, audited) |
| any | pod lost (node failure, OOM kill) | — | `asleep` | resolve committed pause first, else apply [§4.6](04-planes-and-contracts.md#46-turn-lifecycle); retain committed head; outstanding effects reconciled; no automatic replay; UI shows what was not saved |
| any | agent disabled or owner revoked | — | `suspended` | drain if awake |
| any | agent deleted | — | `deleted` | drain without save, purge chain |

A pod is **never** deleted by the hub before its last manifest is committed, except by an
explicit, audited admin action, agent deletion or mandatory isolation fencing (§6.2, §6.6.3).
Report any unsaved loss even on mandatory destruction.

### 6.5.3 What the user sees

The personal home screen ([chapter 2](02-roles-and-journeys.md), mockup 02) shows the state
above and the **unsaved state** of the workspace: "files changed since last save at 14:02
(37 files, 12 MB)", or "may have unsaved changes" when the runtime could not compute it. The
data comes from the turn end event (6.6.4). The same flag is shown in the chat header and on the
agent list (mockup 06, chapter 7).

## 6.6 Snapshots: two archives, one manifest, generations (closes B08)

[ADR-0028](../adr/0028-workspace-snapshots-two-archives.md) records the decision. The previous
wording ("incremental snapshot of the whole workspace at every turn end") is withdrawn; v1 has
exactly the guarantees below.

### 6.6.1 Two archives

| Archive | Content | Written | Size limit | Consistency |
|---|---|---|---|---|
| `home` | `KUMOREN_HOME` minus trusted mounts, `state.db` and all SQLite side files | at **every** turn end (including turns that end in a checkpoint), on sleep, on explicit save and with `job_input` | `workspace.home_max_bytes` | quiesce Engine writes during capture |
| `work` | `/work` minus patterns in `/work/.kumoren/ignore` | on sleep, on explicit save, before a job submit that uses workspace inputs, on reset | `workspace.max_bytes` minus home | consistent with respect to the agent; processes in `terminal` are stopped on sleep, paused (SIGSTOP) during explicit or job-input capture for at most 60 s; otherwise mark explicit saves `fuzzy` and refuse job inputs |

Both are `tar` streams compressed with zstd, uploaded to immutable keys:
`snapshots/<agent_id>/home/<generation>-<sha256>.tar.zst` and
`snapshots/<agent_id>/work/<generation>-<sha256>.tar.zst`.

### 6.6.2 Manifest and generation

A **manifest** names one `home` archive and one `work` archive. Each commit creates a new
generation; a turn-end commit references a new `home` archive and the **previous** `work`
archive.

| Field | Type | Meaning |
|---|---|---|
| `agent_id` | UUID | owner of the chain |
| `generation` | integer, strictly increasing | this manifest |
| `parent_generation` | integer | the head this commit was based on |
| `reason` | `turn_end`, `sleep`, `explicit_save`, `job_input`, `reset`, `restore_point` | why it was written |
| `home.key`, `home.sha256`, `home.bytes`, `home.entries`, `home.written_at_generation` | | the `home` archive |
| `work.key`, `work.sha256`, `work.bytes`, `work.entries`, `work.written_at_generation`, `work.fuzzy` | | the `work` archive (may be from an older generation) |
| `work_dirty` | `{state: clean / dirty / unknown, files, bytes, since, changed_paths_ref}` | unsaved state of `/work` at commit time |
| `runtime_version`, `engine_version`, `home_format` | strings | for rollback rules (6.8.4) |
| `turn_id`, `checkpoint_id` | optional | the turn or checkpoint this commit closes |
| `epoch` | integer | hub epoch at commit |
| `created_at` | timestamp | |
| `acl_index_sha256`, `lineage_digest` | SHA-256 | verified per-entry index and immutable source/version bindings for both archives (§8.4.5) |

The manifest is stored in PostgreSQL (`workspace_manifests`) and its canonical JSON digest is the
manifest digest. The head pointer is `agent_snapshot_head(agent_id, generation, manifest_sha256)`.

The hub signs the canonical source manifest after validation. Its digest excludes the detached
signature. The derivative wake view never replaces the head. A later commit names the actual
filtered files it saves; it cannot reintroduce a removed entry via a cached index or old handle.

### 6.6.3 Commit protocol

Use [§4.5.1](04-planes-and-contracts.md#451-endpoints) for methods, auth and responses.
Persist one client `snapshot_request_id` on the Hub turn or maintenance record before upload;
first begin atomically records it and reserves one generation per agent and request. Deduplicate
begin and PUT per kind, commit per request, storing immutable request digest and outcome with
each transition. Reject changed bytes or binding. After lost replies look up by ID first; return
an authorized committed result without another CAS. A replay never returns credentials.

1. For each new archive begin against the same base, workspace epoch and purpose, binding its
   length and digest. Use the assigned turn token for turn saves, the registered pod credential
   only for a Hub-authorized maintenance or sleep intent (including out-of-turn explicit save). For every write recheck current writer,
   intent, access, pod, epochs and base; resume only the same authorized intent after takeover.
   Bound uploads to ten minutes from reservation; after expiry fence the unfinished request
   before replacing it. Never replace an unknown commit.
2. PUT to the Hub. Verify length, digest, safe paths, index and lineage and store immutably with
   `x-amz-checksum-sha256`. Only the Hub knows the storage key and uses S3 credentials.
3. Submit the manifest and digests for commit.
4. The hub verifies **both** archives named by the manifest: for a new archive, the store's
   checksum and size from `HEAD` equal the manifest; for an archive carried over from an older
   generation, it is the same key already verified. Only new immutable versions need a checksum read; for carried versions verify the pinned
   version and prior signed checksum, fail closed on missing or mutable identity. If a new object lacks a checksum,
   the hub verifies by reading the object (postflight reports this mode as slow).
5. In one transaction the hub checks the current epoch, checks the prevalidated lineage version, signs and inserts the manifest and moves the head
   pointer with compare-and-set on `parent_generation`. A failed compare-and-set returns
   `generation_conflict`. Restore or reset increments the workspace epoch. On any epoch mismatch, even after intervening commits, the Hub instead
   returns `workspace_restored` to the old pod: it must discard its archive, must not rebuild the
   manifest, and is deleted; wake resumes from the new head. Test restore_point racing turn end
   with a live pod: one linear head, no automatic rebase.
6. Only then acknowledge saved state; a pause still requires the separate §4.5.2 yield.

An archive uploaded but never committed is garbage and is removed by the sweeper after 24 hours.

### 6.6.4 Unsaved state

At every turn end the runtime walks `/work` (metadata first: path, size, mtime) and compares it
with the index stored alongside the last `work` archive. The result goes into `work_dirty`. The
walk has a 2 s budget; when exceeded, `state: unknown`. The UI never claims "saved" when the
state is `dirty` or `unknown`. Save the complete changed/deleted path list as a protected
sidecar of the home commit (same ACL and retention); missing or partial evidence means unknown.
Metadata equality alone cannot prove clean: require a matching content digest for each entry
within the same budget, otherwise unknown. Test equal size and preserved mtime after rewrite.

### 6.6.5 Durability promises

- A file in `/work` is durable only when a committed manifest references a `work` archive that
  contains it. Until then it survives only as long as the pod.
- For workspace inputs commit a consistent full `work` archive in a `job_input` generation
  before submission. Quiesce writers as for explicit save; on timeout, missing/ignored inputs
  or fuzzy capture refuse submission. Resolve `snap:sha256:…` only through this signed manifest;
  stage only declared authorized paths, never a third standalone archive or private `home`.
  In the job transaction pin generation, immutable versions, digest and lineage before enqueue;
  serialize with GC and reject a missing pin. Retain through execution, retries and reconciliation.
  Recheck access at staging; retention is not permission ([§10](10-models-and-compute.md)).
- Before publishing a personal task workspace revision (including return or rework), require a
  successful consistent explicit save and pin its immutable authorized output in the task update
  under the same GC guard. Missing receipt or changed inputs block publication. Multi-caller
  tasks use authorized immutable Hub references only ([§7](07-team-agents-and-tasks.md)).
- Before the agent states to the user that something is saved, it must call the `workspace.save`
  tool, which returns the committed generation. The system instructions require this receipt,
  and the runtime rewrites no text; the UI flag remains the source of truth.
- If a pod dies after a turn end but before sleep, the user loses `/work` changes since the last
  `work` archive. The chat shows "files since 14:02 were not saved and are lost"; the hub never
  presents a lost file as existing.

### 6.6.6 Limits, retention and restore points

- Over `home_max_bytes` at turn end: the commit is refused, the turn ends with
  `home_too_large`, the previous generation stays the head. In `save_failed` show authorized
  size categories, not private files. Under audited maintenance compact only rebuildable data
  or raise the approved limit and retry with a fresh save ID after definitive refusal. Preserve
  session bindings, live work and the pinned work archive; if unsafe stay blocked. Never offer
  workspace reset as a home repair.
- Over `workspace.max_bytes` at sleep: the `work` archive is not written, the pod goes to
  `save_failed` with reason `work_too_large`; the user can delete files, add ignore patterns or
  export the workspace.
- Retention: the last `snapshot.keep_generations` manifests (default 10) plus one per day for
  `snapshot.keep_days` (a setting, default 7). Keep pinned manifests beyond rotation until the last consumer releases its pin; retain all referenced versions.
  Backup retention of the object store is a separate setting (`backup.retention`,
  [chapter 13](13-operations-and-recovery.md)).
- **Restore to an older generation** creates a **new** generation that references the old
  archives (`reason: restore_point`); history stays linear and auditable. Restoring a snapshot
  never rolls back Hindsight banks or the hub conversation record
  ([chapter 8](08-memory-and-knowledge.md)).
- **Reset workspace, keep memory** commits a generation with the current `home` and an empty
  `work` archive.
- Deleting a user or an agent triggers hub purge of all manifests, archive versions and delete markers.

## 6.7 Resume API

The resume API is how a paused turn continues after the pod slept. The general Runtime API
envelopes, error format and compatibility rules are owned by
[chapter 4](04-planes-and-contracts.md); this section defines the lifecycle-specific parts.

### 6.7.1 Checkpoints

A synchronous mutation that needs no human decision can finish within the running turn. Bind
the plan first (§4.13), then end the invocation. Start the next invocation in that turn only
after the hub has recorded the definitive gateway outcome and linked it to the outstanding call.
An ambiguous result blocks progress (§4.14); loss of the turn follows §4.6, not a synthetic yield.

For a wait, a checkpoint is a native `AwaitingResult` transition, not a serialized BEAM stack. The Engine:

1. validates the complete response before fan-out, rejects mixed or parallel effects and
   permits **one effectful call per invocation**;
2. binds the `operation_key` to the agent, session, original turn, call id/ordinal, tool, authority
   and the canonical final arguments digest; a missing binding, a missing key or changed arguments
   must not execute;
3. proposes `pending_approval`, `pending_job` or `pending_call`, stops further tool dispatch and
   model calls, stores the canonical versioned pre-result transcript plus the outstanding call
   identity, key, deadline and checkpoint, commits the `home` generation, and then terminates the
   isolated invocation after the checkpoint is durably acknowledged. This happens before any
   further dispatch.

A checkpoint record stores `checkpoint_id`, `turn_id`, `kind`, `tool_call_id`, the generation,
`pre_result_ref`, `continuation_marker`, the operation key and its deadline. The marker encodes
schema version, step sequence and next state (`AwaitingResult`); it is control data, not a prompt.
Bind the transcript digest, ACL lineage, tool schema, argument hash and working-context references
to that row. No placeholder answer is inserted. The hub verifies the committed generation and
persists the checkpoint with its pending work and audit in one fenced transaction (§4.11.4).
On acknowledgement loss use only the [§4.5.2 read-back rules](04-planes-and-contracts.md#452-rules).
The reaper recognizes a committed pause; without a committed checkpoint never infer a
yield from process death, a cache file or the transcript alone. Block effects on an invalid yield.

### 6.7.2 Continuation turn

Deliver only an eligible, unsuppressed final outcome. For jobs the sole join contract is
[§10.14](10-models-and-compute.md#1014-job--checkpoint-join-b07); for loss and recovery use
[§4.6](04-planes-and-contracts.md#46-turn-lifecycle). A continuation is a **new isolated
invocation**, not a restored call stack. Use the [turn envelope](04-planes-and-contracts.md#451-endpoints).
`expected_generation` is the checkpoint generation. Resolve the outstanding call with the
recorded result or definitive refusal, never approval alone. For jobs deliver the authorized
summary, status, artifact digests and bounded log tail; for calls the answer, artifacts and cost.

The hub rechecks the session, source lineage, actor, checkpoint and generation before returning
any transcript or result. The Engine decodes the versioned prefix and marker, verifies the digest
and exactly one outstanding matching call, then applies `AwaitingResult → Observed` with `payload`
as that call's sole tool result. Persist the consumed checkpoint ID and linked result atomically
in the hub before further reasoning; after a crash recover the committed step, never the effect.
A marker is neither user input nor a fabricated human message. Unknown formats, mismatches or
revoked dependencies block resume. Never substitute a cached result or replay a proposed action.
Only the gateway can authorize an approved attempt; a spent `once` requires a fresh decision
under §4.14, even before send. A re-proposal with a new call ID for the same logical effect
returns `already_resumed`. Changed parameters require a distinct binding and approval.

Rules:

- If the restored generation is older than `expected_generation` the runtime refuses with
  `stale_workspace`; the hub deletes the pod and wakes again from the head. A newer generation
  is accepted only for a descendant with the identical pending session prefix and binding (turn-end commits between pause and resume are possible for other sessions of a
  team agent).
- Claim by checkpoint atomically. Redelivery before consumption addresses the same durable turn;
  after consumption return `already_resumed`. A duplicate cannot create a new invocation.
- For a recovery delivery (§4.6) resume the durable post-consumption step if present. Do not
  discard recovery as a duplicate of the original delivery or apply its result twice. Fence the
  lost invocation first; reject a second recovery claim for that checkpoint.
- A continuation is itself a background start (the user may be gone): the background start
  check runs before it (chapter 5).
- If the checkpoint's Kumoren Engine session no longer exists (user reset the session) the continuation
  is recorded as `orphaned`, an ACL-checked notice is shown in the chat as a system note, and nothing
  runs.
- The Engine and gateway enforce the selected route: main, retry, compression-helper and
  child requests carry the turn token's `mdl` and go only to the model gateway. Independent
  fallbacks and unused helpers are disabled. A mismatched actual route fails the turn; a missing
  selection is refused before dispatch.

### 6.7.3 Lifecycle endpoints

[§4.5](04-planes-and-contracts.md#45-runtime-api-v1) owns all pod endpoints, authentication,
errors and process registration. For an eligible personal background process, enforce the
registered binding and original Hub deadline.
Retry a lost POST with the same identity; a replay never spawns a second process,
reopens a closed ID or extends the deadline. A new turn, checkpoint, save, restart or failover
cannot pause or reset it. Enforce it locally even if disconnected: allow graceful shutdown only
within the remaining time, then kill the process tree by the deadline. On takeover revalidate the pod and registry (§4.5.2); on lost supervision or
failed revalidation stop the tree or fence and destroy the pod; never respawn from a registry row.

After failed launch or verified exit, DELETE under §4.5.2; retry a lost acknowledgement. Reconcile the durable registry with the live
supervisor after restart and before sleep. `background_processes` is a cross-check, not a start
time or proof of exit. Return `409 busy` on any live or unconfirmed process, even with count
zero; close stale registrations only with verified exit or pod destruction.

User and admin side (browser and automation, OIDC session or personal access token):

| Method and path | Purpose |
|---|---|
| `GET /api/v1/agents/{id}/runtime` | state, runtime version, head generation, unsaved state |
| `POST /api/v1/agents/{id}:wake` / `:sleep` | explicit wake or sleep |
| `POST /api/v1/agents/{id}/workspace:save` | explicit save; returns the generation |
| `GET /api/v1/agents/{id}/snapshots` | list of generations with reason, sizes, versions |
| `POST /api/v1/agents/{id}/snapshots/{generation}:restore` | new generation referencing an old one |
| `POST /api/v1/agents/{id}/workspace:reset` | reset workspace, keep memory |
| `GET /api/v1/agents/{id}/workspace:export` | download the authorized filtered view of both archives as one bundle via the protected read gate (chapter 8) |
| `POST /api/v1/agents/{id}/session:reset` | force reset of a stuck Kumoren Engine session |

## 6.8 Runtime rollout

![Runtime rollout](mockups/21-runtime-rollout.png)

### 6.8.1 Model

The runtime image is a **hub setting**, not a Helm value: one global image digest plus an
optional pin per team. A pin is the canary. Agents take a new image only at their next wake;
an awake agent is never restarted in the middle of a turn
([ADR-0019](../adr/0019-review-items-and-v1-guards.md)). The hub of release R talks to runtimes of
releases R and R−1, that is the current and the previous `runtime_api` minor within one major
([chapter 4.10](04-planes-and-contracts.md#410-versioning-and-compatibility)).

| Setting | Who sets it | Effect |
|---|---|---|
| `runtime.images` (registered digests) | platform admin | a digest becomes selectable only after it is registered with its Kumoren Engine version and SBOM reference |
| `runtime.global` | platform admin | the image for every agent without a team pin |
| `runtime.pins[team]` | platform admin; team admin may set a pin only to a digest that passed the eval gate | the image for the team's agents (personal agents of members whose primary team is that team, and the team's team agents) |
| `runtime.pin_mode` | platform admin | `next_wake` (default) or `drain_idle` (idle agents are put to sleep now and wake on the new image when next needed) |

### 6.8.2 Eval gate

A digest can become global or a pin only after the runtime eval suites pass on it: platform
skill suites, the safety bucket at 100 %, the B05 boundary probes (6.3.3), and a wake test with a
reference workspace ([chapter 14](14-performance-and-quality.md)). The gate result is stored with
the digest; a digest without a passed gate is shown as "not eligible".

### 6.8.3 Progress and rollback

Progress is computed from data the hub already has: awake pods by digest, turns per runtime
version in the last hour, error and `wake_failed` rate per version, wake p95 per version. A
rollback is moving the pin (or the global setting) back. Agents awake on the bad version are
drained at their next idle moment; with `force_drain` they finish the current step, save and
sleep immediately.

### 6.8.4 `KUMOREN_HOME` written by a newer Kumoren Engine

Compatibility depends on the versioned session and checkpoint format, never a SQLite migration.
Discard `state.db` and rebuild it after a change. Every manifest records `engine_version` and
`home_format`, and:

- An agent whose head `home` was written by a newer `home_format` than the target image supports
  stays on the version that wrote it (**sticky**), and the rollout view lists it under "held
  back".
- The admin may resolve a held-back agent by (a) leaving it on the newer version, or (b)
  restoring the last generation written by the older format, which loses the turns in between
  (shown with their count before confirmation, audited).
- Kumoren Engine releases that declare `home_format` backward compatible do not cause holds.

### 6.8.5 Screen 21: runtime rollout

- **Role:** platform admin (all actions); team admin (view own team, set or clear the team pin to
  an eligible digest); security auditor (read-only).
- **Actions:** register a digest; run the eval gate; set the global image; set or clear a team
  pin; switch pin mode; drain idle agents; force-drain a version; resolve held-back agents.
- **API calls:** `GET /api/v1/admin/runtime/images`; `POST /api/v1/admin/runtime/images`;
  `POST /api/v1/admin/runtime/images/{digest}:evaluate`; `PUT /api/v1/admin/runtime/global`;
  `PUT /api/v1/teams/{team_id}/runtime-pin`; `DELETE /api/v1/teams/{team_id}/runtime-pin`;
  `GET /api/v1/admin/runtime/rollout` (progress by digest, errors, wake p95, held-back list);
  `POST /api/v1/admin/runtime/rollout:drain-idle`; `POST /api/v1/admin/runtime/versions/{digest}:force-drain`.
- **States:** *loading* — skeleton rows, the last known global digest shown immediately;
  *empty* — no pins: "All agents use the global image"; *error/denied* — a team admin who tries to
  pin a non-eligible digest gets "eval gate not passed" with a link to the report; a member
  sees `403` and the page is not in navigation; an eval run that fails shows the failed cases;
  *recovery* — after a rollback the progress panel shows agents still awake on the old version
  with their expected drain time, and held-back agents with the two resolution actions.

## 6.9 Failure modes

| Failure | Detection | Behaviour |
|---|---|---|
| Image pull fails | pod event | `wake_failed`; turn input stays queued; one retry after 30 s; then the user sees the error and the admin an alert |
| Restore digest mismatch | `restore` check | `wake_failed: restore_rejected`; head unchanged; alert; the admin may restore an older generation |
| Object store unavailable at wake | `restore` timeout | `wake_failed: store_unavailable`; triggers requeued with back-off |
| Object store unavailable at turn end or sleep | begin, upload or commit failure | §6.5.2; any delivered text is marked unsaved, no yield until durable acceptance |
| Pod OOM-killed or lost mid-turn | pod watch | resolve pause and recovery under §4.6; never blind replay |
| Hub failover during commit | epoch check | the old leader's commit fails; the runtime retries `commit` with the same manifest against the new leader; compare-and-set makes it idempotent |
| Terminal process ignores SIGTERM | drain timer | SIGKILL after 20 s |
| `exec.sock` missing | terminal backend | tool call fails `terminal_unavailable`; never falls back to `agent` |
| Archive contains forbidden entry | unpack check | rejected, audited as a security event |

## 6.10 Acceptance

1. From the `terminal` container, writes to `KUMOREN_HOME`, to `KUMOREN_HOME/skills/`, and to any
   path loaded by Kumoren Engine as configuration or code fail; the postflight probe proves it.
2. From the `terminal` container, no TCP or UDP port on loopback belongs to the `agent`
   container, and calls to the hub, model gateway and MCP gateway without a token return `401`.
3. A `home` archive containing a symbolic link, `config.yaml`, `plugins/` or `hooks/` is rejected
   at restore; a `work` archive containing `../x`, an absolute path, a hard link, a device file or
   a link resolving outside `/work` is rejected.
4. A planted `/work/evil.beam` or `/work/.kumoren/config.yaml` remains inert data. A link
   `/work/h -> /home/agent/.kumoren` is rejected without traversing it.
5. Every turn end commits a new generation with a new `home` archive and the unchanged `work`
   reference; the head pointer moves only after both digests are verified.
6. Killing the pod after a turn end and before sleep loses only `/work` changes since the last
   `work` archive; the UI showed them as unsaved before the kill and shows them as lost after.
7. A job with workspace inputs is never submitted without a committed `job_input` generation.
8. With the object store down at sleep, the pod is not deleted and the agent shows
   `save_failed`.
9. A continuation delivered twice runs once; a continuation against an older restored generation
   is refused with `stale_workspace`.
10. Only the MCP gateway executes the approved call; the continuation receives its recorded
    result and cannot execute it again, even under a fresh model call id.
11. Setting a team pin moves only that team's agents at their next wake; moving the pin back
    returns them; an agent whose `home` was written by a newer `home_format` is held back and
    listed.
12. 20 parallel wakes with a 1.5 GiB workspace of many files meet p95 ≤ 10 s, measured with full
    restore (no lazy restore).
13. The Engine yields by durably acknowledging the checkpoint and ending the isolated
    invocation; a mixed batch or a second effectful call is refused, and a re-proposal under a
    fresh model call id returns `already_resumed` without execution.
14. Main, retry, helper and child model requests carry the selected `mdl`; an auxiliary route or
    hidden fallback is refused, and a mismatched actual route fails the turn.

15. Delete `state.db`, restart after checkpoint commit but before acknowledgement and deliver the
    outcome twice. One matched result survives, no repeated effect occurs, and a corrupt prefix or
    missing lineage blocks resume. A mixed snapshot passes AT-B04 (§8.4.5) before any pod read.
16. Two authorized callers A then B on one warm team agent: reject shell, file and process
    requests even through delegation. Seed A markers in legacy `/work`, scratch, a process
    environment and a package cache in the test fixture. B sees no names, content or change in
    behavior. Repeat after sleep, restore and revocation; unprovable cleanup prevents reuse.
17. Lose POST and DELETE replies, replay both, substitute a foreign owner, pod or epoch, start
    another turn and restart the Hub. One spawn at most, unchanged timestamps, no cross-owner
    close, no sleep on a false zero count. At the original deadline no descendant survives,
    even during a turn. A late registration replay cannot revive it.

18. Overflow private home with dirty nonempty work. Block the next turn, compact and retry;
    verify the same work bytes, pinned digest and unchanged pending call. No reset or false pause.
19. Race GC with submission; reject missing, fuzzy and loose archives. Rotate beyond retention,
    revoke before staging and verify a retained object grants no read. Refuse unsaved task output.
20. Try init handles after expiry, from the same-UID agent and across wakes. Verify no secret in
    archives or shared mounts. Test a slow digest walk (`unknown`), never a false clean state.
21. Repeat boundary checks on Kubernetes and rootless Podman; fail admission if the driver cannot
    isolate secrets, process trees or user homes. Team and service profiles have no shell mounts.

22. Lose a continuation immediately before and after result consumption, then lose its recovery.
    One matching result at most, no second recovery, no replayed call. With a committed new pause
    only its normal join runs; with unresolved effects no Engine invocation runs.

## 6.11 Decision records

- Used: [ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md) (agent pod per agent),
  [ADR-0008](../adr/0008-code-sandbox.md) (terminal container and compute plane),
  [ADR-0014](../adr/0014-agent-runtime-hermes-python.md) (native Kumoren Engine),
  [ADR-0019](../adr/0019-review-items-and-v1-guards.md) (two archives, rollout by pin, guards),
  [ADR-0022](../adr/0022-background-start-check-and-revocation.md) (background start check, [chapter 5](05-identity-and-security.md)),
  [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md) (epoch-checked mutations, [chapter 4](04-planes-and-contracts.md)),
  [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md) (job and checkpoint join, [chapter 10](10-models-and-compute.md)).
- Created: [ADR-0025](../adr/0025-terminal-file-boundary.md) — terminal file boundary (closes
  review B05); [ADR-0028](../adr/0028-workspace-snapshots-two-archives.md) — workspace snapshots:
  two archives, one manifest, generations (closes review B08).