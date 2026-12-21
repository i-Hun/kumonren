# 14. Performance and quality

Values marked * are assumptions; pilot measurements replace them before growth ([ADR-0031](../adr/0031-capacity-sizing.md)).

## 14.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table). Test tools are not shipped.

## 14.2 Load vocabulary: accounts are not turns

- Accounts 1,000; daily active 50–70 %*; awake pods `P` 100–170 at peak; turns 30–60 % of `P`*.
- `P ≈ u × (s + runtime.idle_timeout) / 60 min` = `P ≈ u × (s + 12 min) / 60 min` at the default
  12 minutes (`u` peak-hour session starts, `s` mean session). Never assume `P = A` (accounts).
- At `runtime.max_awake` a wake queues and shows its position; no pod stays `Pending`.

## 14.3 Per-dimension capacity of the agent pool

- Per dimension `d` (CPU, memory, pods, IPs, disk): `pods_per_node[d]` from allocatable / request;
  `nodes = max over dimensions of ceil(P / pods_per_node)`; then reserve and HA. No dedup or
  lazy-restore discount.
- Pod 0.5 vCPU, 1.5 GiB* (limit 3), 4 GiB disk (limit 11 GiB); runtime image 3 GiB, 6 GiB during a
  rollout. Node reserve 0.4 vCPU, 2.5 GiB, 10 GiB; DaemonSets 0.4 vCPU, 1 GiB, 5 pods.
- 8 vCPU / 32 GB nodes, pods per node: CPU 7.2 vCPU → 14 (raw 16); memory 29.8 GiB − 2.5 − 1 = 26.3 GiB
  → 17; pods and IPs 105; disk ≈ 77.13 GiB → 19. CPU binds; raw floor **7 (`P`=100), 11
  (`P`=170)**; 8–13 after reserve.
- Reserve and HA steps: burst `ceil(1.2 × step 1)` (recomputed from the measured peak-to-mean
  ratio), +1 node, even count for two domains → **12–18 nodes**.
- Always-on comparison line: `1,000 × 0.5 vCPU = 500 vCPU` → **≥ 63** raw (`500 / 8 = 62.5`), 72
  after reserve (`1,000 / 14`).
- Disk in bytes: 100 GB → 19 requests, 100 GiB leaves 84 GiB → 21; 14 requests reserve 56 GiB but
  14 limits need 154 GiB (7 fit). Measure real usage, else lower density.
- IP sign-off needs a dated cluster-team report (§11.13); `PF-K8S-04` checks quota only. Compare
  free IPs with additional peak demand (reserve, control, jobs, rollout overlap, node-loss
  replacements, still-addressed `Terminating` pods); refresh each wave. Missing evidence blocks
  sign-off; the installer never gets cluster access.
- A 1 Gbit/s node fails with a named capacity error.
- Control: 16.5 vCPU / 31.5 GiB → **4 control nodes**; bundled database +3 (4 vCPU, 16 GiB each).
  `max_connections` ≥ 100.

| Service ×2 | Request per replica |
|---|---|
| Hub | 2 vCPU, 4 GiB |
| Model gateway | 1 vCPU, 2 GiB |
| MCP gateway | 0.5 vCPU, 1 GiB |
| Egress proxy | 0.5 vCPU, 0.5 GiB |
| Web front | 0.25 vCPU, 0.25 GiB |
| Hindsight | 4 vCPU, 8 GiB (total 8 vCPU, 16 GiB) |

- Database*: 40 events of 1 KiB and 3 audit rows per turn, 30 turns/user/day → ~1 GiB data and
  2–3 GiB WAL per day at `D` = 700; replaced by measured bytes per turn.
- Object store*: distinct objects of retained manifests counted once; 17 pairs at 30 MiB `home` and
  0.5 GiB `work` → ~9 GiB per agent, 8.79 TiB for 1,000 (not an upper bound); stress 85 GiB per agent.
- Wakes: 3 GiB/s through the hub leader both ways (16.2 GiB/s for TP-SC-05), 0.6 GiB/s per node at
  four wakes; pods get zero original archive bytes. Compute follows `compute.teamQuotas`.

## 14.4 Burst after morning login and schedules

- `runtime.max_concurrent_wakes` 20, 4 per node: 120 wakes/min at 10 s; logins within 30–45 minutes;
  a batch of 300 drains in 150 s, the 285th starts after 140 s.
- Schedules pass the §5.6 start check first; budget ≥ 300 simultaneous checks without cache discount.
- TP-SC-05: 300 schedules at t=0 plus one arrival per 2 s through 598 s; FIFO wait
  `10 × floor((r−1)/slots)` s; 108 slots, ≥ 27 nodes, `runtime.max_awake` ≥ 600. Not a default; the
  20-slot run is a negative control; measure by cohort and overall.
- Wait p95 > 30 s → add slots or nodes; schedule peak above wake throughput for > 2 minutes →
  resize or queue; never move due times silently.

## 14.5 Price by node-hours

`node_hours_month = Σ over pools (nodes(t) summed over the hours of the month)` (`Σ pools Σ hours nodes(t)`): example 16,790
fixed, 10,670 autoscaled. No savings subtracted; night floor 4 nodes; costs per accepted result
include failures.

## 14.6 Service level objectives

Over 28 days, working hours 08:00–20:00: availability 99.5 % non-`5xx` (excluding `upstream_*`,
`model_busy`); warm first token p95 ≤ 4 s + model; cold wake (`kumoren_wake_duration_seconds`,
workspace < 2 GiB) p50/p95/p99 ≤ 5/10/30 s, hard 60 s, success ≥ 99.5 %; gateway and recall p95 ≤
300 ms, recall skipped ≤ 1 %; snapshot and approval card p95 ≤ 3 s; failover ≤ 30 s; Mattermost p95
≤ 2 s; compute admission ≤ 60 s; zero lost or duplicate actions; no hard-limit overrun; RPO 15 min,
RTO 4 h. Availability error budget (0.5 %) goes to planned maintenance first; a release consuming >
half the remaining budget in its first week is a rollback candidate.

## 14.7 Alert rules

Rule file `deploy/alerts/kumoren-rules.yaml`; thresholds are `alerts.*` values; each `runbook_url`
resolves to a [§13.11](13-operations-and-recovery.md#1311-incident-runbooks) row. Ticket alerts are
in italics:

- Backup: `KumorenWalArchiveAge`, *`KumorenBaseBackupMissing`*, *`KumorenRestoreDrillOverdue`*,
  *`KumorenRestoreDrillFailed`*, *`KumorenRpoRtoAboveTarget`*.
- Queue: `KumorenObanQueueDepth` (> 1,000), `KumorenObanJobAge` (> 5 min), `KumorenObanDiscarded`,
  `KumorenUnpairedJoinHalves`.
- Hub: `KumorenNoLeader`, `KumorenDatabaseDown`, *`KumorenLeaderFlapping`*,
  *`KumorenDatabaseConnections`*, *`KumorenDatabaseDiskUsage`* (ticket > 80 %, pages > 90 %).
- Wakes: `KumorenWakeFailureRate`, `KumorenSaveFailed`, *`KumorenWakeLatency`*,
  *`KumorenWakeQueueWait`* (p95 > 30 s or `P` ≥ 95 % of `runtime.max_awake`), *`KumorenAgentPoolSaturation`*.
- Access: `KumorenIdpStatusErrors`, `KumorenLoginErrors`, *`KumorenBackgroundDeferred`*,
  *`KumorenCertificateExpiry`*, *`KumorenEgressDenied`*, `KumorenAuditChainBroken`.
- Models: `KumorenHindsightDown`, *`KumorenModelEndpointFailing`*, *`KumorenReservationsExpired`*,
  *`KumorenRecallSkipped`*.
- Outbound: `KumorenOutboxBacklog`, `KumorenOutboundKeyCollision`, `KumorenNeedsReview` (ticket at
  24 h; unknown age pages), `KumorenUpgradeStuck`.

`PO-ALERT-01` proves WAL, drill and Oban alerts are scraped; `alerts.enabled: false` without
`alerts.externalRules: true` is invalid. Alerts never override the
[pilot stop](15-pilot-and-rollout.md#1571-criteria).

## 14.8 Agent evals and regression gates

- Safety, B05 probes, memory isolation, delegation and MCP suites: 100 %. Skills: suite threshold.
  Wake test: p95 ≤ 10 s on 20 parallel. Models: P1–P6.
- Runtime digest: skill drop ≤ `evals.maxRegression` (2); wake p95 ≤ +20 %.
- Paired cases run three times; failing all three is a regression. Evals call sandbox doubles only.
  Each run stores `eval_run_id`, image digests, model and actual route, per-case score, cost, duration.

## 14.9 Test plan from review §3

Agree SLOs and queue limits first. G1 compile fixtures: TP-STK-08–10 must not compile (job ID as
checkpoint ID; missing unknown-outcome variant; raw `Dynamic` to a typed handler) while a positive
twin compiles; TP-STK-11 bad input gives a typed failure and no dispatch; TP-STK-12 resumes a killed
turn from its checkpoint with no replayed effect and no default model.

| Test | Setup | Pass |
|---|---|---|
| `TP-STK-01` | dated effort and per-session memory baseline | exists before the slice |
| `TP-STK-02` | steward diff of two 2,000-line versions | first render ≤ 1 s; memory in budget |
| `TP-STK-03` | 500-row agents table; 5,000-line log stream | no dropped frames; lag ≤ 1 s |
| `TP-STK-04` | 100 streamed turns to 100 sessions | hub CPU ≤ 2 vCPU |
| `TP-STK-05` | OIDC test IdP; pod watch | state change ≤ 2 s |
| `TP-STK-06` | drop stream 30 s during pending approval | restored from `since`; one answer row |
| `TP-STK-07` | actual vs `TP-STK-01` | ≤ 1.5 × baseline |
| `TP-STK-09` | omit unknown-outcome variant | non-exhaustive match |
| `TP-STK-10` | raw `Dynamic` / undecoded `Result` to typed handler | rejected |
| `TP-Q-01` | 1,000 runtime schedules changed/deleted | fire at new time; deleted never |
| `TP-Q-02` | leader stopped across a schedule time | catch-up once or skip with notice; never twice |
| `TP-Q-03` | time zone change across DST (test clock) | new zone; no double or lost run |
| `TP-Q-04` | teams weighted 1:1:2, 300 jobs each, saturated | vCPU-minutes within ±10 % over 1 h |
| `TP-Q-05` | Toxiproxy cuts PostgreSQL before commit, 1,000 times | zero lost or duplicated |
| `TP-Q-06` | 50 leader kills and SIGSTOPs; PG16 freeze after `FOR SHARE` (TCP open); loop statements past the watchdog, direct and pooled; single-host Podman lease expiry | stale commits rejected; zero independent duplicates; new turns ≤ 30 s |
| `TP-Q-07` | drop `NOTIFY` 5 min | delays only; zero lost entries |
| `TP-Q-08` | sum lost/duplicated actions over `TP-Q-01`…`07` | exactly 0 |
| `TP-Q-09` | domain SQL, outbox and `Oban.insert` in one `Repo.transaction` | all or none |
| `TP-Q-10` | invalid input, transient failure, stale epoch, duplicate delivery | typed `Result`; no retry on invalid input; bounded backoff; no stale/duplicate effect |
| `TP-AC-01` | foreign team and user banks | denied, audited |
| `TP-AC-02` | summary over two teams' documents | ACL intersection |
| `TP-AC-03` | group removal after publication, compression, sleep | revoked |
| `TP-AC-04` | forget, restore, let window pass | visible only to the owner during the restore window, absent after |
| `TP-AC-05` | two callers of one team agent | caller isolation |
| `TP-AC-06` | changed argument after `once` approval | `approval_stale`; no upstream call |
| `TP-AC-07` | tainted turn delegates | hop inherits taint |
| `TP-IN-01` | gateway auth before LiteLLM | invalid token or model refused |
| `TP-IN-02` | streams cut; provider continues, period rolls over, invoice twice | ±2 %; hold maximum until verified billing, settle billed usage once against the original period per request id |
| `TP-IN-03` | agentgateway unknown scope | denied |
| `TP-IN-04` | Hindsight without validator; direct pod access | refuses to start; NetworkPolicy refuses |
| `TP-IN-05` | endpoint failing P3/P4 | incompatible; no substitution |
| `TP-SC-01` | 4 pilot weeks | pilot report |
| `TP-SC-02` | 1,000 profiles on HA | all wake; store footprint within 10 % of §14.3 |
| `TP-SC-03` / `TP-SC-04` | 100 / 170 awake | SLOs for 1 h; pool CPU ≤ 85 % |
| `TP-SC-05` | §14.4 burst | wait p95 ≤ 30 s; zero failed wakes |
| `TP-SC-06` | 500 jobs from 5 teams during `TP-SC-04` | chat SLOs unaffected; fairness as `TP-Q-04` |
| `TP-SC-07` | node loss at 170 | turns `interrupted`; wake elsewhere ≤ 60 s |
| `TP-SC-08` | model double `429` for 30 s and 90 s | uncertain billing holds the maximum, no automatic retry; one `model_busy`; no duplicate charge |
| `TP-SC-09` | leader CPU, Oban wait, PostgreSQL CPU | > 70 %, p95 > 5 s or > 60 % at 170 opens a second-hub ADR before wave 3 |
| `TP-SC-10` | exhaust CNI pool; omit/expire report | capacity rejected |
| `TP-SC-11` | 100 GB vs 100 GiB, two-digest rollout | 19 vs 21; no silent loss |
| `TP-OP-01` | outside admin, IS-01 | docs only |
| `TP-OP-02` | IS-02 bundled; IS-03 on HA per profile | §16.3 passes independently |
| `TP-OP-03` | IS-04 air gap, company CA | bundle verifies locally; missing image fails closed |
| `TP-OP-04` | outbound policy, negative probes | undeclared egress denied |
| `TP-OP-05` | upgrade N−1 → N with data | pre/postflight pass; no HA outage |
| `TP-OP-06` | mixed N/N−1, rollback after N snapshots | N−1 accepts expanded schema; unsupported mixes refused |
| `TP-OP-07` | restore without source cluster | drill passes; RTO ≤ target |

## 14.10 Measurement and reporting

`GET /api/v1/admin/capacity-report` shows inputs, steps, node-hours and measured values. G4
needs TP-SC-10/11 and measured cost.

## 14.11 Failure modes

Full pool or slow store: add capacity, never lazy restore. Measured value outside assumption:
recompute before the next wave. Judge model changed: rerun the baseline. `PO-ALERT-01` fails: the
install refuses the company profile.

## 14.12 Open items

- Schedule spreading needs owner-consent and due-time rules ([§5.8](05-identity-and-security.md#58-offline-grants-and-schedules)); not assumed in sizing.

## 14.13 Acceptance

1. Report: CPU binds; floor 7 and 11; always-on ≥ 63. 2. Reserve after the max. 3. No discount.
4. Full pool queues wakes. 5. Every alert has a runbook. 6. Stopped WAL fires `KumorenWalArchiveAge`;
last drill older than 2× schedule fires `KumorenRestoreDrillOverdue`; 1,001 jobs in a paused queue
fire `KumorenObanQueueDepth`. 7. One safety failure blocks a digest. 8. Before G5 record every
applicable §14.9 result (profile exclusions with reasons): TP-SC-01 from four pilot weeks before
wave 2, the rest on HA, pilot-dependent runs repeated before G4. 9. `TP-Q-08` and `TP-SC-*` reports
show zero lost or duplicate actions and continuations.

## 14.14 Decision records

ADR-0031, ADR-0009, ADR-0018, ADR-0024, ADR-0026–0029.
