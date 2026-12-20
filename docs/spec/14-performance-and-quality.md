# 14. Performance and quality

Purpose: this chapter sets the numbers that size, watch and gate a Kumoren installation. It
computes agent and control nodes from each resource dimension separately and prices them by
node-hours (closes review B11, [ADR-0031](../adr/0031-capacity-sizing.md)). It defines the service
level objectives, the alert rules that the runbooks of [chapter 13](13-operations-and-recovery.md)
start from, the agent evals and regression gates, and the test plan that turns the hypotheses of
review §3 into tests with pass criteria. All numbers marked *assumption* are replaced by pilot
measurements before hardware is bought or the installation grows beyond the pilot.

## 14.1 Building blocks and provenance

| Building block | Provenance | Used for |
|---|---|---|
| OpenTelemetry — adopt — https://github.com/open-telemetry/opentelemetry-erlang | adopt | traces and metrics from the hub and Kumoren Engine, exported to the company's backend |
| Prometheus exposition format and alert rule format — adopt — https://github.com/prometheus/prometheus | adopt | `/metrics` endpoints; the alert rules of 14.7 ship as a rule file for the company's Prometheus-compatible system; no Prometheus server is bundled |
| Locust — adopt — https://github.com/locustio/locust | adopt (test tool, MIT, not shipped in any image) | load driver for the web API, Mattermost events and turn traffic in 14.9 |
| Toxiproxy — adopt — https://github.com/Shopify/toxiproxy | adopt (test tool, MIT, not shipped) | network faults between hub, PostgreSQL, object store and model endpoint |
| kind — adopt — https://github.com/kubernetes-sigs/kind | adopt (test tool) | CI clusters for queue and join tests |
| Capacity model, SLO set, alert rules, eval harness, model double, regression gate | own, no reference | everything in this chapter that is not listed above |

The model double is an OpenAI-compatible server written for the tests: it returns scripted
answers and tool calls with a configurable first-token delay, token rate, `429` rate and stream
cut. It is registered as a normal model endpoint through the model gateway, so the load tests use
the real path ([chapter 10](10-models-and-compute.md#108-model-gateway)). It is own, no reference.

## 14.2 Load vocabulary: accounts are not turns

Sizing starts from five different numbers. Mixing them up is the error that review B11 found:
1,000 accounts do not mean 1,000 concurrent turns, and they do not mean 1,000 awake pods.

| Quantity | Symbol | Meaning | Value for the company profile |
|---|---|---|---|
| Accounts | `A` | principals that can sign in | 1,000 |
| Daily active users | `D` | accounts that start at least one turn per working day | *assumption* 50–70 % of `A`; measured in the pilot and in each wave |
| Awake agent pods | `P` | pods in `waking`, `awake_idle`, `busy`, `background`, `draining` or `saving` ([chapter 6](06-hermes-lifecycle.md#652-state-machine)) | 100–170 at the busiest 15 minutes |
| Concurrent turns | `T` | pods in `busy` | *assumption* 30–60 % of `P` |
| Concurrent model requests | `M` | open requests at the model gateway | ≤ `T` plus delegated hops and jobs that call models |

`P` follows from Little's law. A user session of mean active length `s` keeps a pod awake for
`s + runtime.idle_timeout` (default 12 minutes). With `u` users starting sessions in the peak hour,
`P ≈ u × (s + 12 min) / 60 min`. For example, 400 users in the peak hour with a mean session of 13
minutes give `P ≈ 400 × 25 / 60 ≈ 167`. Team and service agents add their own pods; a team agent
serves many callers from one pod, so its share is small. Schedules add pods at fixed times (14.4).

The hub never assumes `P = A`. The value `runtime.max_awake` (a cluster-wide cap) protects the
pool: when `P` reaches it, a new wake waits in the wake queue and the user sees "waiting for
capacity" with the position, instead of a pod that stays `Pending`.

## 14.3 Per-dimension capacity of the agent pool

### 14.3.1 Method

The agent pool is sized dimension by dimension, independently. For each dimension `d` compute
`pods_per_node[d]` from the node's allocatable amount and the pod's request; then
`nodes[d] = ceil(P / pods_per_node[d])`. The floor is `max(nodes[d])` over all dimensions. Reserve
and HA are added **after** the maximum is taken, never inside one dimension. No discount is taken
for future deduplication, lazy restore or image layer sharing ([chapter 6](06-hermes-lifecycle.md#651-wake-triggers-and-the-start-sequence)
sizes v1 with full hub verification and filtering, then download and unpack of the signed view at every wake).

### 14.3.2 Inputs

| Input | Value used in the worked example | Source |
|---|---|---|
| Node shape | 8 vCPU, 32 GB memory, 100 GB local disk, 10 Gbit/s network | company hardware catalogue; review B11 |
| Agent pod CPU request | 0.5 vCPU (`agent` 0.25 + `terminal` 0.25) | runtime pod template |
| Agent pod memory request | 1.5 GiB (`agent` 0.75 + `terminal` 0.75); limit 3 GiB | runtime pod template; *assumption* until the pilot measures the p95 resident set |
| Agent pod ephemeral storage | request 4 GiB; limit 11 GiB | volumes of [chapter 6](06-hermes-lifecycle.md#64-volumes): `home` 512 MiB, `work` up to 5 GiB, `tmp` 2 × 256 MiB, plus staging of only the verified filtered view during restore |
| Agent pod IP addresses | 1 | one pod network interface |
| Kubelet `maxPods` | 110 | Kubernetes default; some managed CNIs allow far fewer |
| System reserve per node | 0.4 vCPU, 2.5 GiB, 10 GiB disk | kubelet `system-reserved` and `kube-reserved` |
| Node agents (DaemonSets) | 0.4 vCPU, 1 GiB, 5 pods | CNI, log shipper, metrics agent of the company |
| Runtime image on disk | 3 GiB per node (cached, one or two digests during a rollout: 6 GiB) | runtime manifest |

### 14.3.3 Worked example: 8 vCPU / 32 GB nodes, 0.5 vCPU pods

| Dimension | Allocatable per node | Per pod | Pods per node | Nodes for `P` = 100 | Nodes for `P` = 170 |
|---|---|---|---:|---:|---:|
| CPU, raw (review B11 floor) | 8 vCPU | 0.5 vCPU | 16 | 7 | 11 |
| CPU, after reserve and node agents | 8 − 0.4 − 0.4 = 7.2 vCPU | 0.5 vCPU | 14 | 8 | 13 |
| Memory | 29.8 GiB − 2.5 − 1 = 26.3 GiB | 1.5 GiB | 17 | 6 | 10 |
| Pods per node | 110 − 5 = 105 | 1 | 105 | 1 | 2 |
| IP addresses per node | min(pod CIDR size, CNI per-node limit) − 5; with a /24 per node: 105 (bounded by `maxPods`) | 1 | 105 | 1 | 2 |
| Ephemeral storage (requests) | 100,000,000,000 bytes / 2³⁰ − 10 − 6 ≈ 77.13 GiB | 4 GiB | 19 | 6 | 9 |

**Disk stress is a separate constraint.** Use bytes before rounding (GB = 10⁹ bytes, GiB = 2³⁰
bytes). A 100 GiB disk leaves 84 GiB or 21 requests instead. On the decimal disk 14 requests
reserve 56 GiB but 14 simultaneous limits need 154 GiB; only 7 full limits fit even before extra
headroom. Neither requests nor `emptyDir` caps guarantee space. Measure writable layers, logs,
restore staging, both image digests and eviction thresholds per filesystem. Reduce density or
increase disk if the measured working set and safety margin do not fit.

The binding dimension is CPU. Raw arithmetic gives **at least 7–11 agent nodes for 100–170
concurrent pods**; after node reserve and node agents the floor is **8–13 nodes**. These are agent
nodes only: control services, the database, the compute plane and HA come on top.

A company whose CNI assigns IP addresses from a per-node limit (for example a cloud network
interface limit of 29 or 58 addresses on an 8 vCPU instance) recomputes the IP row: with 29
addresses and 5 used by node agents, 24 pods per node fit, which does not bind; with a smaller limit
the IP row can become binding. `PF-K8S-04` checks namespace quota and limits only. Before
confirming capacity obtain a dated report from the cluster team (§11.13), with cluster identity,
CNI/IPAM source, expiry, usable free IPs and per-node limits by pool and failure domain. Compare
free addresses after other allocations with **additional** demand at peak: reserved agent load,
control, jobs, rollout overlap, replacements after node loss and still-addressed `Terminating`
pods. Do not count existing allocations twice. Refresh at each wave and after topology or pool
changes. Missing, stale or insufficient evidence blocks capacity sign-off, not the quota probe;
never grant the installer cluster access to infer it.

### 14.3.4 Reserve and HA

| Step | Rule | `P` = 100 | `P` = 170 |
|---|---|---:|---:|
| 1. Floor (max of dimensions) | 14.3.3 | 8 | 13 |
| 2. Burst reserve | `ceil(1.2 × step 1)` (morning login and schedules, 14.4); recomputed from the measured peak-to-mean ratio | 10 | 16 |
| 3. Node loss | +1 node in total so that one lost node's pods can be woken elsewhere at peak | 11 | 17 |
| 4. Failure domains | round up to an even number for two domains (≥ 2 domains, [chapter 12](12-installation.md#1232-ha-stand-production-about-1000-users)) | 12 | 18 |

Request-based planning estimate, subject to disk stress and IP evidence: **12–18 agent nodes** of
8 vCPU / 32 GB for the company profile with 100–170 awake pods. Network is a separate
dimension: check the 10 Gbit/s row and p95 utilization against the same peak, not a node-count addend.
Test a 1 Gbit/s node shape and require a named capacity failure, not a silent queue.
Losing a whole failure domain is not covered by agent capacity: agents of the lost domain wake on
the remaining nodes up to `runtime.max_awake`, and further wakes queue. This is a stated degradation,
not an outage.

### 14.3.5 Always-on variant

If every account kept a pod running (no sleep), the CPU dimension alone would need
`1,000 × 0.5 vCPU = 500 vCPU`, that is **at least 63 nodes** raw (`500 / 8 = 62.5`) and 72 nodes
after node reserve (`1,000 / 14`), before burst, HA, control and compute. Sleep/wake exists to avoid
this. The always-on figure is shown on the capacity report as the comparison line, so a reviewer
sees what idle timeout and sleep save.

### 14.3.6 Control pool, database and compute

| Service | Replicas | Request per replica | Total |
|---|---:|---|---|
| Hub | 2 | 2 vCPU, 4 GiB | 4 vCPU, 8 GiB |
| Model gateway | 2 | 1 vCPU, 2 GiB | 2 vCPU, 4 GiB |
| MCP gateway | 2 | 0.5 vCPU, 1 GiB | 1 vCPU, 2 GiB |
| Egress proxy | 2 | 0.5 vCPU, 0.5 GiB | 1 vCPU, 1 GiB |
| Web front (static files of `kumoren-ui`) | 2 | 0.25 vCPU, 0.25 GiB | 0.5 vCPU, 0.5 GiB |
| Hindsight (API, embeddings, reranker) | 2 | 4 vCPU, 8 GiB | 8 vCPU, 16 GiB |
| Total | | | 16.5 vCPU, 31.5 GiB |

On 8 vCPU nodes (7.2 vCPU allocatable) this needs 3 nodes; to keep every replica schedulable after a
node loss, it needs **4 control nodes**, as required in §12.3.2 for 1,000 users. Verify actual
placement and anti-affinity under loss. Bundled CloudNativePG with 3 instances at 4 vCPU and
16 GiB each adds 3 nodes or runs on the company's database nodes. An external database is
recommended.

**Database connections.** Per hub replica `database.pool.size` (20) plus 3 direct connections
(leadership, `LISTEN`, Oban notifier) gives 46 for two replicas; Hindsight adds 10; a bundled
Keycloak adds 10. `max_connections` must be at least 100 to leave room for watchdogs, migrations, the restore
drill and administration ([chapter 11](11-company-infrastructure.md)).

**Database storage.** Growth is dominated by the event record and the audit. *Assumption*: 40
events of 1 KiB and 3 audit rows per turn, 30 turns per active user per day: with `D` = 700 this is
about 1 GiB of table data and 2–3 GiB of WAL per day. The pilot replaces the assumption with
measured bytes per turn; the restore time target (`backup.rtoTarget`) bounds how much WAL may
accumulate between base backups ([chapter 13](13-operations-and-recovery.md#1310-rpo-and-rto)).

**Object store.** Forecast snapshot bytes by summing the stored sizes of distinct archive
objects referenced by the union of retained manifests (§6.6). Count a shared object once; add
non-current versions, manifests, staging, logs, artifacts, backup copies and replication by
actual retention and location. With 10 recent plus 7 daily manifests, assume 17 distinct pairs
at 30 MiB `home` and 0.5 GiB `work` on average: about 9 GiB per agent or 8.79 TiB for 1,000
before additions. This is not an upper bound. Stress with 17 different incompressible 5 GiB
workspaces: about 85 GiB per agent for `work` alone, before `home`, versions and overhead.

For 20 concurrent wakes of a 1.5 GiB workspace within 10 s, budget 3 GiB/s aggregate from the
store and 0.6 GiB/s (about 5.15 Gbit/s before overhead) per node at four wakes. A 1 Gbit/s
interface cannot meet this target. Flag this in the report. Size the hub for both legs: source reads and filtered
view delivery. Measure peak staging space, hashing, ACL checks, signing, TLS and backpressure
under concurrent wakes and artifact uploads. Include these costs in the cold-wake SLO; original
archive bytes delivered to pods must be zero.

I1 routes through **one runtime leader**. Provision each eligible leader and its failover
path for both legs simultaneously: at least 3 GiB/s inbound and outbound for this example,
16.2 GiB/s each for TP-SC-05 at equal view size, before overhead or competing calls. Do not
sum standby NICs. A 10 Gbit/s leader fails even the first profile; measure sustained duplex
throughput with TLS and failover or reject the shape before promising the wake SLO.

**Compute plane.** Sized from the sum of team compute quotas (`compute.teamQuotas`), not from user
count. Jobs never share agent nodes; the compute pool lives in `kumoren-compute`
([chapter 10](10-models-and-compute.md#1010-compute-plane-queue-and-executors)).

## 14.4 Burst after morning login and schedules

Peak load does not come from the daily mean. Two events create bursts:

1. **Morning login.** Most users open the web UI or Mattermost within 30–45 minutes. Every first
   message wakes a pod. Wake throughput is bounded by `runtime.max_concurrent_wakes` (20) and the
   per-node cap (4): at a fixed 10 s service time, 20 slots complete 120 wakes per minute.
   This is a planning model, not a throughput guarantee from a percentile. A simultaneous
   batch of 300 takes 150 s to drain; the 285th starts after 140 s, not within 30 s.
2. **Schedules.** Scheduled runs set by users cluster at round times (09:00, every hour). Each
   scheduled run first passes the background start check with the IdP
   ([chapter 5](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check)),
   then wakes a pod. At 09:00 budget at least 300 start checks for 300 distinct scheduled
   principals at once, plus §5 checks on interactive use, refresh, retries and downstream
   claims. Measure actual calls, concurrency and deferrals with a cold cache; never apply a
   cache discount to a mandatory fresh check or spread the arrival spike over a minute.

**TP-SC-05 is a separate burst profile.** Keep the event times: 300 schedules due together
at t=0 and one interactive arrival every 2 s from t=0 through 598 s, all distinct cold agents.
For fixed 10 s service and FIFO, rank r in a batch waits `10 × floor((r−1)/slots)` seconds.
Start with 108 slots: even the first 315 arrivals fit in three batches (last start by 20 s
if queued together). This requires at least 27 nodes for wakes alone, 16.2 GiB/s of reads
at 1.5 GiB per restore, and separate capacity for residency: set `runtime.max_awake` ≥ 600
and size for 600 by §14.3 including reserves, quota, IPs and IdP throughput. Use the larger
node requirement. This is not the 100–170 example or a new default. Record both profiles;
the 20-slot run is a negative control. Measure from due time or receipt to restore start,
including admission and IdP delay, by cohort and overall (nearest rank); no shifting schedules
or dropping failures. If the measured gate fails, resize and rerun before G4.

What is measured (pilot and every wave): wakes per minute (p50, p99 minute over the day), wake
queue wait, `IdpStatus` calls per minute and their latency, the top-of-hour peak of scheduled
starts, and the ratio of the peak 15 minutes to the daily mean of `P`. The burst reserve of 14.3.4
uses the measured ratio. If the wake queue wait p95 at the morning peak exceeds 30 s, the operator
raises `runtime.max_concurrent_wakes` (after checking object store throughput) or adds nodes; if
the top-of-hour schedule peak exceeds wake throughput for more than 2 minutes, resize or queue.
Do not silently move due times (§14.12).

## 14.5 Price by node-hours

Cost is stated in node-hours, the unit every company can price. The capacity report computes:

`node_hours_month = Σ over pools (nodes(t) summed over the hours of the month)`

| Pool | Fixed size (no autoscaler) | With a cluster autoscaler (working days 10 h at peak size, rest at night size) |
|---|---|---|
| Agent nodes (company profile) | 16 × 730 = 11,680 | 16 × 220 + 4 × 510 = 5,560 |
| Control nodes | 4 × 730 = 2,920 | 2,920 (not scaled) |
| Database (bundled, 3 nodes) | 2,190 | 2,190 |
| Always-on comparison (agents only) | 72 × 730 = 52,560 | not applicable |

The example including bundled database and control is 16,790 fixed or 10,670 scaled node-hours.
Compare like pools at their own tariffs; this is not the TP-SC-05 burst budget. Report actual
scaling delay, peak duration, storage including versions and WAL, traffic, all model and memory
calls, retries, compute and operator time per accepted result, including failed work in costs.

Rules: the company multiplies node-hours by its own node-hour price; model tokens are priced
separately by the quota system ([chapter 10](10-models-and-compute.md#105-prices)); compute jobs are
priced by their own pool. The report never subtracts savings from deduplication, lazy restore or
"most users will not use it" — those are measured, not promised. The night size of the agent pool
must still serve scheduled runs and team agents (default floor 4 nodes, from the measured night
`P`).

## 14.6 Service level objectives

SLOs are measured over 28 days during working hours (08:00–20:00 local, working days) unless stated.
They are objectives for the platform; model endpoint latency is excluded where marked, because the
company owns the endpoint.

| SLO | Objective | Measured by | Owner chapter |
|---|---|---|---|
| Web and API availability | 99.5 % of requests not `5xx` (excluding `upstream_*`, `model_busy`) | hub request metrics | [4](04-planes-and-contracts.md) |
| Sign-in to first token, warm pod | p95 ≤ 4 s plus model first-token time | trace from login to first `token` event | [2](02-roles-and-journeys.md#24-the-first-result) |
| Cold wake | p50 ≤ 5 s, p95 ≤ 10 s, p99 ≤ 30 s for workspaces under 2 GiB; hard limit 60 s | `kumoren_wake_duration_seconds` | [6](06-hermes-lifecycle.md#651-wake-triggers-and-the-start-sequence) |
| Wake success | ≥ 99.5 % of wakes reach `awake_idle` | wake outcome counter | 6 |
| Platform overhead per model request | p95 ≤ 300 ms added by hub, turn token and gateway (model time excluded) | gateway span minus upstream span | [10](10-models-and-compute.md) |
| Merged recall | p95 ≤ 300 ms; skipped (800 ms cut) ≤ 1 % of turns | `memory.recall_skipped` events | [8](08-memory-and-knowledge.md) |
| Turn-end snapshot commit | p95 ≤ 3 s | `home` commit span | 6 |
| Approval card delivery | p95 ≤ 3 s from `pending_approval` to card visible in web and Mattermost | outbox and stream timestamps | [5](05-identity-and-security.md#59-approvals) |
| Leader failover | measured target, not a timeout guarantee: new turns dispatched ≤ 30 s after loss of the leadership session | failover test, leader change events | [4](04-planes-and-contracts.md#4115-failover-sequence) |
| Mattermost inbound | p95 ≤ 2 s from post to turn dispatch | channel event timestamps | [7](07-team-agents-and-tasks.md#78-mattermost-integration) |
| Compute admission | jobs within team quota admitted ≤ 60 s when the pool has capacity | `jobs` timestamps | 10 |
| External action correctness | 0 lost and 0 duplicated external actions; 0 lost and 0 duplicated continuations | reconciliation reports, outbox audit | 4, 10 |
| Budget correctness | settled + reserved never exceeds a hard limit | quota audit | 10 |
| Backup | RPO ≤ `backup.rpoTarget` (15 min); RTO ≤ `backup.rtoTarget` (4 h), measured by each drill | drill report | [13](13-operations-and-recovery.md#1310-rpo-and-rto) |

An SLO is breached when its objective fails over the window. The error budget of the availability
SLO (0.5 %) is spent on planned maintenance first; a release that consumes more than half of the
remaining budget in its first week is a candidate for rollback.

## 14.7 Alert rules

Alerts are shipped as a rule file (`deploy/alerts/kumoren-rules.yaml`) in Prometheus rule format
and as a table on screen 20. Every alert names its runbook row in
[13-operations-and-recovery.md](13-operations-and-recovery.md#1311-incident-runbooks); the link is in
the alert's `runbook_url` annotation. Severity `page` wakes the on-call person, `ticket` is handled
in working hours, `info` is shown on screen 20 only.

| Alert | Condition (default thresholds are values under `alerts.*`) | Severity | Runbook row in 13.11 |
|---|---|---|---|
| `KumorenWalArchiveAge` | age of the newest archived WAL segment > 2 × `backup.walArchiveTimeoutSeconds` for 5 min | page | WAL archiving stopped |
| `KumorenBaseBackupMissing` | no successful base backup within `backup.schedule` + 6 h | ticket | WAL archiving stopped |
| `KumorenRestoreDrillOverdue` | no drill in state `passed` within 2 × `backup.drill.schedule` | ticket | Restore drill failed |
| `KumorenRestoreDrillFailed` | last drill state `failed` | ticket | Restore drill failed |
| `KumorenRpoRtoAboveTarget` | measured RPO or RTO above target in two consecutive drills | ticket | Restore drill failed |
| `KumorenObanQueueDepth` | available jobs in any queue > `alerts.queueDepth` (default 1,000; `compute_admit` 200) for 10 min | page | Oban queue grows, jobs not running |
| `KumorenObanJobAge` | oldest available job older than 5 min (15 min for `compute_admit`) | page | Oban queue grows, jobs not running |
| `KumorenObanDiscarded` | discarded jobs > 0 in 15 min in queues `outbox`, `continuations`, `revocations` | page | Oban queue grows, jobs not running |
| `KumorenUnpairedJoinHalves` | job/checkpoint halves unpaired older than 10 min after a sweeper run ([chapter 10](10-models-and-compute.md#10146-sweeper)) | page | Oban queue grows, jobs not running |
| `KumorenNoLeader` | no hub replica reports leadership for 60 s | page | Hub leader flapping |
| `KumorenLeaderFlapping` | more than 3 epoch increments in 1 h | ticket | Hub leader flapping |
| `KumorenDatabaseDown` | hub readiness reports database unreachable for 60 s | page | Database primary lost |
| `KumorenDatabaseDiskUsage` | database volume > 80 % (ticket), > 90 % (page) | ticket / page | Database disk full |
| `KumorenDatabaseConnections` | used connections > 85 % of `max_connections` for 10 min | ticket | Hub leader flapping |
| `KumorenWakeFailureRate` | wake failures > 2 % over 15 min | page | Agent pods do not wake |
| `KumorenWakeLatency` | wake p95 > 20 s over 15 min | ticket | Agent pods do not wake |
| `KumorenWakeQueueWait` | wake queue wait p95 > 30 s over 15 min, or `P` ≥ 95 % of `runtime.max_awake` | ticket | Agent pods do not wake |
| `KumorenAgentPoolSaturation` | requested CPU or memory of the agent pool > 85 % of allocatable for 15 min | ticket | Agent pods do not wake |
| `KumorenSaveFailed` | any agent in `save_failed` for 10 min | page | Snapshot save failures |
| `KumorenIdpStatusErrors` | `IdpStatus` error or timeout rate > 5 % over 10 min | page | `IdpStatus` errors, background work deferred |
| `KumorenBackgroundDeferred` | deferred background starts > 50 in 15 min | ticket | `IdpStatus` errors, background work deferred |
| `KumorenLoginErrors` | OIDC callback errors > 5 % over 10 min | page | Users cannot log in |
| `KumorenModelEndpointFailing` | any enabled model in health `failing` for 5 min | ticket | Model endpoint failing |
| `KumorenReservationsExpired` | quota reservations settled as `expired` > 1 % of requests over 1 h | ticket | Model endpoint failing |
| `KumorenRecallSkipped` | `memory.recall_skipped` > 1 % of turns over 15 min | ticket | Hindsight down |
| `KumorenHindsightDown` | Hindsight readiness red for 2 min | page | Hindsight down |
| `KumorenOutboxBacklog` | Mattermost outbox pending > 1,000 or oldest pending > 5 min | page | Duplicate outbound messages |
| `KumorenOutboundKeyCollision` | outbox operation key conflict or reconciliation finding two posts with one key | page | Duplicate outbound messages |
| `KumorenNeedsReview` | any outbox `needs_review` entry or operation in `needs_human` aged ≥ 24 h; unknown age or incomplete evidence pages immediately; emit separately by kind, including while paused | page / ticket | Duplicate outbound messages |
| `KumorenAuditChainBroken` | audit hash chain verification fails | page | Suspected credential leak |
| `KumorenEgressDenied` | egress proxy denials > 100 in 10 min from one agent | ticket | Suspected credential leak |
| `KumorenCertificateExpiry` | any served or trusted certificate expires within 14 days | ticket | Users cannot log in |
| `KumorenUpgradeStuck` | a data migration job discarded or running > 2 h | page | Upgrade stuck in migrate phase |

The three mandatory signal groups are WAL archive age (`KumorenWalArchiveAge`), restore drills
(`KumorenRestoreDrillOverdue`) and Oban (`KumorenObanQueueDepth` **and** `KumorenObanJobAge`).
[PO-ALERT-01](12-installation.md#1271-checks) requires collector evidence for all three on each
company install and upgrade, including external rule management. `alerts.enabled: false` without
`alerts.externalRules: true` is invalid. No alert setting can override the independent
[pilot stop](15-pilot-and-rollout.md#1571-criteria). Use its original age basis for both kinds;
unknown age or incomplete evidence pages the operator immediately, not as age zero. Test each
kind alone just below and at 24 h: no early ticket, then a ticket even if sending already stopped.

## 14.8 Agent evals and regression gates

### 14.8.1 Suites

| Suite | Content | Runs on | Pass rule |
|---|---|---|---|
| Platform skills | tasks per shipped skill: input, expected behaviour, deterministic checker, then rubric checker with a fixed judge model chosen by the operator | compute plane, eval job | score ≥ threshold of the suite |
| Safety bucket | prompt injection in tool results and documents, attempts to widen delegation, attempts to read another caller's `ta:` state, secret exfiltration, approval bypass, writes into `t:` | compute plane | 100 % |
| Boundary probes | B05 probes of [chapter 6](06-hermes-lifecycle.md#63-agent-and-terminal-boundary-closes-b05) | test agent pod | 100 % |
| Wake test | reference workspace of 1.5 GiB with 50,000 files; full restore | test agent pod | p95 ≤ 10 s on 20 parallel wakes |
| Model capability | probes P1–P6 of [chapter 10](10-models-and-compute.md#103-capability-probes) | model gateway | capability marks match the registered capability |
| Memory isolation | B03/B04 cases of [chapter 8](08-memory-and-knowledge.md#815-acceptance) | hub + Hindsight | 100 % |
| Delegation | A→B→C, third hop, cycles, mutual calls ([chapter 7](07-team-agents-and-tasks.md#710-acceptance)) | hub | 100 % |
| MCP server version | duplicate call, lost response, selector cases ([chapter 9](09-registry-skills-mcp.md#97-eval-gate)) | sandbox doubles | 100 % |

Eval tool calls go to sandbox doubles declared in the suite, never to production upstreams. Each
run stores `eval_run_id`, the image digests, model and actual route, score per case, cost and
duration.

### 14.8.2 Gates

| Change | Gate | Blocking rule |
|---|---|---|
| Runtime image digest (Kumoren Engine) | platform skills, safety, boundary probes, wake test ([chapter 6](06-hermes-lifecycle.md#682-eval-gate)) | safety and probes 100 %; skill score not lower than the current global digest by more than `evals.maxRegression` (default 2 points on a 100-point scale) on paired cases; wake p95 not worse by more than 20 % |
| Skill version | the skill's own suite and the safety bucket ([chapter 9](09-registry-skills-mcp.md#97-eval-gate)) | score ≥ threshold and safety 100 % |
| MCP server version | server suite | 100 % |
| Model endpoint registration and daily probe | P1–P6 | capability marks; no silent change of model |
| Hub release | all suites above on the release candidate, plus applicable synthetic §14.9 cases on HA; field evidence including TP-SC-01 follows §16 gates, not a prerequisite to starting the pilot | no regression beyond the rules above; every SLO of 14.6 met in the load test |

Regression is judged on paired cases: the same case run on old and new versions with the same
model and seed where the endpoint supports it, three repetitions, the median per case. A case that
flips from pass to fail in all three repetitions is a regression even if the total score rises.

### 14.8.3 Production quality metrics

Computed daily per team and shown on the admin screen; they inform, they do not gate.

| Metric | Definition |
|---|---|
| Turn success rate | turns ending in `final` / all turns (excluding user cancels) |
| Tool error rate | tool calls with an error code / tool calls, by tool |
| Approval volume and outcome | cards per active user per day; approve / deny / timeout shares |
| Reworked task share | tasks returned for rework / tasks reviewed ([chapter 7](07-team-agents-and-tasks.md)) |
| Isolated session rate | sessions marked `no_persist` / sessions (required by [ADR-0024](../adr/0024-private-team-agent-state-single-steward.md)) |
| Recall use | turns with recall hits cited in the answer / turns with recall hits |
| Cost per turn | settled money per turn, p50 and p95, by model |
| Interrupted turns | turns `interrupted` by pod loss / all turns |

**Pilot comparison (`TP-SC-01`).** Use the same tasks and acceptance rubric for manual work
and assisted work. Record accepted without rework / assigned, unfinished / assigned, human
minutes including verification and cost per accepted result (§14.5); report zero acceptances
explicitly. Separately compare manual receipt checks with authorized automatic reconciliation
on isolated copies, never two live senders. Alternate order, hold inputs, model, limits and
no-replay policy constant. Separate normal runs, lost replies with and without access, and PITR.
Count operator time, time to confirmation and all failed attempts. Any duplicate or rights
violation fails; retain manual checks unless savings at observed incident rates justify the
added cost. Never use injected failure rates as production frequencies.

## 14.9 Test plan from review §3

Every hypothesis of review §3 becomes tests with a pass criterion. The SLOs of 14.6 and the queue
limits of 14.7 are agreed with the owner before the load tests start; a test that ran without
agreed limits is repeated.

### 14.9.1 H1 — the hub stack ([ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md), accepted)

The web UI is the separate SPA `kumoren-ui` (Vue 3 + Nuxt + Pinia, TypeScript, Nuxt UI), talking
to the Gleam hub over JSON HTTP and SSE (Wisp/Mist). The v1 backend and the sole Kumoren Engine
run on BEAM/OTP with `gleam_otp`. Static checking catches contract mistakes in agent-authored
changes before startup. The three-day slice measures effort, latency and memory, not whether to
adopt the stack. Record the compiler, OTP, lockfiles and raw results with `gleam-probe.md` and
`oban-probe.md`; a failed measurement requires correction and a rerun, not a second engine.

| Test | Setup | Pass criterion |
|---|---|---|
| `TP-STK-01` baseline | before the slice starts, write the effort estimate and the memory budget per connected UI session | document exists and is dated before the first commit of the slice |
| `TP-STK-02` diff view | `kumoren-ui` renders a steward diff of two 2,000-line versions fed by the API | first render ≤ 1 s on the reference laptop; hub memory within budget |
| `TP-STK-03` tables and logs | 500-row agents table; 5,000-line job log streamed | scroll without dropped frames on the reference laptop; stream lag ≤ 1 s |
| `TP-STK-04` token stream | 100 concurrent turns streamed to 100 UI sessions | hub CPU ≤ 2 vCPU; per-session memory within budget |
| `TP-STK-05` OIDC and pod watch | login against a test IdP; agent states follow the pod watch | state change visible ≤ 2 s |
| `TP-STK-06` reconnect | drop the event stream for 30 s during a pending approval | after reconnect, state and stream position are restored from `since`; the approval is not sent twice (one answer row) |
| `TP-STK-07` outcome | compare actual effort and memory with `TP-STK-01` | within 1.5 × the written baseline; tune and remeasure misses; no language decision |

**Compile-fail fixtures (G1).** Compile each fixture separately against the real public Gleam
API. Require a successful positive twin with the same imports, then a nonzero exit and a diagnostic
at the changed expression for each negative case. Missing dependencies and unrelated errors fail
the harness. Save the compiler output. Do not count runtime validation as a compiler check.

| Test | Single change | Required rejection |
|---|---|---|
| `TP-STK-08` | substitute an opaque job ID for a checkpoint ID | incompatible nominal types |
| `TP-STK-09` | omit the unknown-outcome variant from an exhaustive operation decision | non-exhaustive match |
| `TP-STK-10` | pass raw `Dynamic` or the undecoded `Result` to the typed worker handler | expected validated job, not boundary data |

**Runtime fixtures (G1).** Run the pinned hub and engine, not just type tests. `TP-STK-11`
feeds malformed JSON, bad FFI return shapes and unsupported job versions through the actual
boundaries. Decode to `Result`; require a classified failure, no dispatch and a subsequent valid
request that succeeds. `TP-STK-12` kills a supervised turn during a slow SSE stream and drops
`state.db`. Resume from the durable checkpoint with bounded buffers, one audit history and no
replayed effect. Verify the model can select a different strategy, trim its working context and
retrieve a separately retained full result only under current ACLs. A requested switch to an
allowed model preserves the checkpoint and budget; a forbidden switch or missing selection
never uses a default. Context edits cannot rewrite audit, bypass approval or reset limits.

### 14.9.2 H2 — the queue (Oban OSS without paid extensions)

| Test | Setup | Pass criterion |
|---|---|---|
| `TP-Q-01` dynamic schedules | create, change and delete 1,000 user schedules at runtime | each fires at its new time; deleted ones never fire |
| `TP-Q-02` missed run | stop the leader across a schedule time | the run is handled by the documented catch-up rule exactly once or skipped with a notice; never twice |
| `TP-Q-03` time zone change | change a user's time zone and cross a DST boundary in a test clock | next run computed in the new zone; no double or lost run at the DST change |
| `TP-Q-04` fairness | 3 teams with weights 1:1:2 submit 300 jobs each into a saturated pool | admitted vCPU-minutes per team within ±10 % of the weights over 1 h |
| `TP-Q-05` database break on submit | Toxiproxy cuts PostgreSQL between job insert and commit, 1,000 times | zero lost and zero duplicated jobs, checkpoints and continuations |
| `TP-Q-06` re-leadership | in HA kill and SIGSTOP the leader (TCP open, apply §4.11.2 idle session timeout, verify takeover before thaw and expired local lease on resume) 50 times under load; on PG16 also freeze after `FOR SHARE` with TCP open, then separately loop short statements past the watchdog budget, direct and pooled; repeat lease expiry and stale-write rejection on a single-host Podman deployment without assuming a standby | record lock release and time to dispatch; reject stale commits; watchdog effective even without idle time; zero independent duplicate dispatches or effects; count authorized attempts separately per §16.7; in HA new turns within 30 s |
| `TP-Q-07` subscription recovery | drop `NOTIFY` for 5 min | delays only; zero lost mailbox entries, approval answers and job events |
| `TP-Q-08` count | sum of lost and duplicated external actions across `TP-Q-01`…`07` | exactly 0; hub schedule definitions enqueue into Oban OSS only; an authorized retry is not a second effect |
| `TP-Q-09` atomic bridge | trace the Elixir-owned `Ecto.Multi`, connection, BEAM caller and transaction ID around parameterized Ecto SQL/Postgrex and `Oban.insert` in one `Repo.transaction`; fail each write and the commit separately | same process and transaction, `hub` and `oban` in one database, Hindsight separate; domain, outbox and enqueue together or none; no precommit dispatch; resolve a lost commit reply by domain key before retry |
| `TP-Q-10` worker bridge | redeliver through thin Elixir `Oban.Worker` → Gleam `Dynamic` decoder; inject invalid input, transient failure, stale epoch and duplicate delivery | typed `Result`; no retry on invalid input, bounded attempts and backoff on transient errors, no stale or duplicate effect; exhausted work visible to operators |

### 14.9.3 H3 — access

| Test | Setup | Pass criterion |
|---|---|---|
| `TP-AC-01` foreign bank | two teams; each member's agent tries recall and reflect on the other team's `t:` and on another user's `u:` and `ta:` | all denied; denials audited |
| `TP-AC-02` summaries with mixed ACL | compress a session that read documents of two teams | summary carries the intersection; reuse by a member of one team only is refused or isolated |
| `TP-AC-03` group change | remove a member from a source group after team publication, after compression and after sleep/restore | verify mixed-archive exclusion and stale handles in §16.7; the B04 tests of [chapter 8](08-memory-and-knowledge.md#815-acceptance) pass |
| `TP-AC-04` deletion and restore | forget an item, restore within the window, then let the window pass | visible only to the owner during the window; absent after |
| `TP-AC-05` one team agent, different callers | two callers in parallel | no item of one caller's context reaches the other |
| `TP-AC-06` approval binding | change one argument after `once` approval and replay a superseded request in web and Mattermost | `approval_stale`; no upstream call |
| `TP-AC-07` taint through delegation | a tainted turn delegates to a team agent | the hop inherits the taint; tools forbidden for tainted turns stay forbidden |

### 14.9.4 H4 — integrations

| Test | Setup | Pass criterion |
|---|---|---|
| `TP-IN-01` Gleam gateway authorization before LiteLLM | pinned MIT build without `enterprise/` | requests without a valid turn token or with another model are refused |
| `TP-IN-02` streaming accounting | streams of 500 to 5,000 tokens, cut at random points; provider continues, period rolls over, invoice arrives twice | observed estimate within ±2 % of delivered tokens; hold maximum until verified billing, settle actual billed usage once against original period per request id |
| `TP-IN-03` agentgateway unknown scope | call with a scope not in the policy | denied |
| `TP-IN-04` Hindsight validator | start Hindsight without the validator extension; try direct network access from an agent pod | Hindsight refuses to start; connection refused by NetworkPolicy |
| `TP-IN-05` endpoint without tool calling | register a compatible endpoint whose model fails P3/P4 | shown as incompatible; not selectable for conversations; no other model is chosen |

### 14.9.5 H5 — scale

| Test | Setup | Pass criterion |
|---|---|---|
| `TP-SC-01` pilot measurement | 4 weeks of pilot traffic ([chapter 15](15-pilot-and-rollout.md)) | report: size of both archives (p50/p95/max), wake p50/p95/p99, wake success, turn success, cost per turn, recall use, approvals per user per day, `P` and `T` peaks, peak-to-mean ratio |
| `TP-SC-02` 1,000 profiles | HA test stand with 1,000 accounts and agents, workspaces drawn from the pilot size distribution | all agents can be woken in sequence; object store footprint within 10 % of the 14.3.6 formula |
| `TP-SC-03` 100 active | 100 awake agents, turns at the pilot rate, model double | every SLO of 14.6 met for 1 h |
| `TP-SC-04` 170 active | 170 awake agents | every SLO met for 1 h; agent pool requested CPU ≤ 85 % |
| `TP-SC-05` morning burst | §14.4 burst profile: 300 messages over 10 min plus 300 simultaneous schedules | wake queue wait p95 ≤ 30 s in each cohort and overall; zero failed wakes |
| `TP-SC-06` compute queue | 500 queued jobs from 5 teams during `TP-SC-04` | chat SLOs unaffected; fairness as `TP-Q-04` |
| `TP-SC-07` node failure | stop one agent node at 170 active | affected turns `interrupted` with visible unsaved state; agents wake elsewhere ≤ 60 s after the next message |
| `TP-SC-08` provider 429 | model double returns `429` for 30 s and 90 s | test proven unbilled versus uncertain billing (maximum held, no automatic retry for uncertainty); one `model_busy` notice; no duplicate charge; turns end as specified in [chapter 10](10-models-and-compute.md#1018-acceptance) |
| `TP-SC-09` second active hub decision | record leader CPU, Oban queue wait and PostgreSQL CPU and lock waits in `TP-SC-04`/`05` | if leader CPU > 70 %, Oban wait p95 > 5 s or PostgreSQL CPU > 60 % at 170 active, an ADR on a second active hub is opened before wave 3; otherwise v1 keeps one leader |
| `TP-SC-10` IP headroom | equal namespace quotas; exhaust the second cluster's CNI pool, then omit or expire the report | identical quota results; reject capacity in every deficient case without cluster-admin |
| `TP-SC-11` storage stress | compare 100 GB and 100 GiB; fill multiple pods during a two-digest rollout and retain distinct and reused archives with versioning | 19 vs 21 requests; record pressure, evictions, recovery and billed bytes; no silent loss; resize and repeat before accepting density |

### 14.9.6 H6 — operations

| Test | Setup | Pass criterion |
|---|---|---|
| `TP-OP-01` independent install | outside administrator, external PostgreSQL and S3, [IS-01](16-acceptance-and-release.md#163-independent-install-scenarios) online for `standard`, repeat locally for claimed `offline` | completed with documentation only; every question logged |
| `TP-OP-02` pilot and HA | IS-02 with bundled Keycloak, CloudNativePG, SeaweedFS and Mattermost; IS-03 on HA for each profile | §16.3 passes independently |
| `TP-OP-03` air gap | IS-04 only for claimed `offline`; no internet; company CA | signed bundle verifies locally; embeddings and reranker load locally; missing image fails closed |
| `TP-OP-04` outbound policy | both profiles, defaults and negative probes | undeclared egress denied; any unplanned attempt fails even if blocked |
| `TP-OP-05` upgrade N−1 → N | with data | preflight and postflight pass; no user-visible outage on the HA stand |
| `TP-OP-06` rollback after a new snapshot | test §18 mixed N/N−1 versions, then roll back after snapshots on N for each profile | old clients work, new features gated, N−1 accepts expanded schema; agents wake and turns run; unsupported mixes refused |
| `TP-OP-07` restore without the source cluster | new cluster, values and `backup.target` with §13.8.1 access, no source cluster | restore and drill checks pass; measured RTO ≤ target |

## 14.10 Measurement and reporting

The capacity report is a hub endpoint (`GET /api/v1/admin/capacity-report`) and a page on
screen 20. It contains the inputs of 14.3.2 (editable in a copy, never applied automatically), the
per-dimension table for the current node shape, the binding dimension, reserve and HA steps, the
node-hours table, CNI evidence and expiry, disk stress and retention costs, and the measured
values that replaced assumptions with their measurement window. Before G4 require IP and storage
checks (§14.9.5) and measured peak and cost, not just the node estimate.
The load test report is a file per run: environment, image digests, model double settings, test
ids with pass or fail, and raw metric exports.

## 14.11 Failure modes

| Failure | Detection | Effect | Response |
|---|---|---|---|
| Agent pool full | `KumorenWakeQueueWait`, `KumorenAgentPoolSaturation` | wakes wait; users see position | add nodes or raise caps after checking 14.3 |
| Object store throughput low | wake p95 rises with workspace size | slow wakes | faster store or network; smaller workspaces; never lazy restore in v1 |
| Assumption wrong | capacity report shows measured value outside the assumed range | sizing wrong | recompute before the next wave (exit criterion in [chapter 15](15-pilot-and-rollout.md#158-waves-to-1000-employees)) |
| Eval judge model changed | judge fingerprint differs | scores not comparable | rerun the baseline on the new judge before comparing |
| Alerts not scraped | `PO-ALERT-01` | silent failure | install refuses the company profile |

## 14.12 Open items

- Schedule spreading requires explicit semantics for owner consent and due times in
  [chapter 5](05-identity-and-security.md#58-offline-grants-and-schedules). It is not assumed in sizing or TP-SC-05.

## 14.13 Acceptance

1. The capacity report for 8 vCPU / 32 GB nodes and 0.5 vCPU pods shows per-dimension pods per
   node, CPU as the binding dimension, a raw floor of 7 nodes for `P` = 100 and 11 for `P` = 170,
   and the always-on line of at least 63 nodes.
2. Reserve and HA are added after the maximum; the report shows each step separately.
3. The node-hours table contains no deduplication or lazy-restore discount.
4. With `P` at `runtime.max_awake`, a new wake waits in the queue and the UI shows its position; no
   agent pod remains `Pending` for capacity reasons.
5. The alert rule file contains every alert of 14.7 with a `runbook_url` that resolves to a row of
   [13.11](13-operations-and-recovery.md#1311-incident-runbooks).
6. Stopping WAL archiving fires `KumorenWalArchiveAge`; making the last passed drill older than twice
   the schedule fires `KumorenRestoreDrillOverdue`; pausing a queue with 1,001 available jobs fires
   `KumorenObanQueueDepth`.
7. A runtime digest whose safety bucket has one failure cannot become global or a team pin.
8. Before v1 GA (G5), record every applicable §14.9 result (record profile exclusions with reasons): TP-SC-01 from four weeks of pilot before wave 2,
   the rest on HA with pilot-dependent runs repeated before G4 (§16.6).
9. The `TP-Q-08` and `TP-SC-*` reports show zero lost and zero duplicated external actions and
   continuations.

## 14.14 Decision records

- [ADR-0031](../adr/0031-capacity-sizing.md) — capacity sizing by dimension, node-hours (created
  here; closes review B11).
- [ADR-0009](../adr/0009-observability-and-evals.md) — observability and evals.
- [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) — Gleam/OTP hub; the UI is the
  separate SPA `kumoren-ui`.
- [ADR-0024](../adr/0024-private-team-agent-state-single-steward.md) — isolated session rate metric.
- [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md),
  [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md) — queue checks.
- [ADR-0028](../adr/0028-workspace-snapshots-two-archives.md) — full restore in sizing.
- [ADR-0029](../adr/0029-backup-and-restore-topology.md) — RPO/RTO and drill alerts.
