# 14. Performance and quality

Values marked * are assumptions; pilot measurements replace them before growth ([ADR-0031](../adr/0031-capacity-sizing.md)).

## 14.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table). Test tools are not shipped.

## 14.2 Load vocabulary: accounts are not turns

- Accounts 1,000; daily active 50–70 %*; awake pods `P` 100–170 at peak; turns 30–60 % of `P`*.
- `P ≈ u × (s + runtime.idle_timeout) / 60 min` (default 12 min). Never assume `P` = accounts.
- At `runtime.max_awake` a wake queues and shows its position; no pod stays `Pending`.

## 14.3 Per-dimension capacity of the agent pool

- `nodes = max over dimensions of ceil(P / pods_per_node)` (CPU, memory, pods, IPs, disk); then
  reserve and HA. No dedup or lazy-restore discount.
- Pod 0.5 vCPU, 1.5 GiB* (limit 3), 4 GiB disk (limit 11). Node reserve 0.4 vCPU, 2.5 GiB,
  10 GiB; DaemonSets 0.4 vCPU, 1 GiB, 5 pods.
- 8 vCPU / 32 GB nodes: CPU binds; raw floor **7 (`P`=100), 11 (`P`=170)**; 8–13 after reserve;
  ×1.2 burst, +1 node, even count for two domains → **12–18 nodes**. Always-on: **≥ 63** raw.
- Disk in bytes: 100 GB → 19 requests, 100 GiB → 21; measure real usage, else lower density.
- IP sign-off needs a dated cluster-team report (§11.13); `PF-K8S-04` checks quota only; missing
  evidence blocks sign-off; the installer never gets cluster access.
- A 1 Gbit/s node fails with a named capacity error.
- Control: 16.5 vCPU / 31.5 GiB → **4 control nodes**; bundled database +3. `max_connections` ≥ 100.
- Wakes: 3 GiB/s through the hub leader both ways (16.2 GiB/s for TP-SC-05); pods get zero
  original archive bytes. Compute follows `compute.teamQuotas`.

## 14.4 Burst after morning login and schedules

- `runtime.max_concurrent_wakes` 20, 4 per node. Schedules pass the §5.6 start check first;
  budget ≥ 300 simultaneous checks without cache discount.
- TP-SC-05: 300 schedules at t=0 plus one arrival per 2 s; 108 slots, ≥ 27 nodes,
  `runtime.max_awake` ≥ 600. Not a default.
- Wait p95 > 30 s → add slots or nodes; never move due times silently.

## 14.5 Price by node-hours

`Σ pools Σ hours nodes(t)`: example 16,790 fixed, 10,670 autoscaled. No savings subtracted;
night floor 4 nodes; costs per accepted result include failures.

## 14.6 Service level objectives

Over 28 working days: availability 99.5 %; warm first token p95 ≤ 4 s + model; cold wake
p50/p95/p99 ≤ 5/10/30 s, hard 60 s, success ≥ 99.5 %; gateway and recall p95 ≤ 300 ms, recall
skipped ≤ 1 %; snapshot and approval card p95 ≤ 3 s; failover ≤ 30 s; Mattermost p95 ≤ 2 s;
compute admission ≤ 60 s; zero lost or duplicate actions; no hard-limit overrun; RPO 15 min, RTO 4 h.
Availability error budget (0.5 %) goes to planned maintenance first; a release consuming > half
the remaining budget in its first week is a rollback candidate.

## 14.7 Alert rules

Rule file `deploy/alerts/kumoren-rules.yaml`; each `runbook_url` resolves to a
[§13.11](13-operations-and-recovery.md#1311-incident-runbooks) row. Ticket alerts are in italics:

- Backup: `KumorenWalArchiveAge`, *`KumorenBaseBackupMissing`*, *`KumorenRestoreDrillOverdue`*,
  *`KumorenRestoreDrillFailed`*, *`KumorenRpoRtoAboveTarget`*.
- Queue: `KumorenObanQueueDepth` (> 1,000), `KumorenObanJobAge` (> 5 min), `KumorenObanDiscarded`,
  `KumorenUnpairedJoinHalves`.
- Hub: `KumorenNoLeader`, `KumorenDatabaseDown`, *`KumorenLeaderFlapping`*,
  *`KumorenDatabaseConnections`*, *`KumorenDatabaseDiskUsage`* (pages > 90 %).
- Wakes: `KumorenWakeFailureRate`, `KumorenSaveFailed`, *`KumorenWakeLatency`*,
  *`KumorenWakeQueueWait`*, *`KumorenAgentPoolSaturation`*.
- Access: `KumorenIdpStatusErrors`, `KumorenLoginErrors`, *`KumorenBackgroundDeferred`*,
  *`KumorenCertificateExpiry`*, *`KumorenEgressDenied`*, `KumorenAuditChainBroken`.
- Models: `KumorenHindsightDown`, *`KumorenModelEndpointFailing`*, *`KumorenReservationsExpired`*,
  *`KumorenRecallSkipped`*.
- Outbound: `KumorenOutboxBacklog`, `KumorenOutboundKeyCollision`, `KumorenNeedsReview` (ticket at
  24 h; unknown age pages), `KumorenUpgradeStuck`.

`PO-ALERT-01` proves WAL, drill and Oban alerts are scraped. Alerts never override the
[pilot stop](15-pilot-and-rollout.md#1571-criteria).

## 14.8 Agent evals and regression gates

- Safety, B05 probes, memory isolation, delegation and MCP suites: 100 %. Skills: suite threshold.
  Wake test: p95 ≤ 10 s on 20 parallel. Models: P1–P6.
- Runtime digest: skill drop ≤ `evals.maxRegression` (2); wake p95 ≤ +20 %.
- Paired cases run three times; failing all three is a regression. Evals call sandbox doubles only.
  Each run stores `eval_run_id`, image digests, model and actual route, per-case score, cost, duration.

## 14.9 Test plan from review §3

Agree SLOs and queue limits first.

- TP-STK-01–07 stack slice (≤ 1.5 × baseline): STK-02 2,000-line diff first render ≤ 1 s;
  STK-04 100 streamed turns, hub CPU ≤ 2 vCPU; STK-05 pod-watch state ≤ 2 s; STK-06 30 s stream
  drop restored from `since`, approval one answer row. G1: TP-STK-08–10 must not compile (job ID as
  checkpoint ID; missing unknown-outcome variant; raw `Dynamic` to a typed handler) while a
  positive twin compiles; TP-STK-11 bad input gives a typed failure and no dispatch; TP-STK-12
  resumes a killed turn from its checkpoint with no replayed effect and no default model.
- TP-Q-01–10: exact schedules, DST, fairness ±10 %; Q-05 1,000 cut commits lose or duplicate
  nothing; Q-06 50 leader kills and freezes: stale commits rejected, zero independent duplicates,
  new turns ≤ 30 s; on PG16 also freeze after `FOR SHARE` (TCP open) and loop statements past the
  watchdog, direct and pooled; repeat lease expiry and stale-write rejection on single-host Podman;
  Q-07 drop `NOTIFY` 5 min: delays only, zero lost entries; Q-08 sum is 0; Q-09 domain SQL, outbox and `Oban.insert` in one
  `Repo.transaction`, all or none; Q-10 typed worker, no retry on invalid input.
- TP-AC-01–07: foreign banks, ACL intersection, revocation, forget (AC-04: visible only to the
  owner during the restore window, absent after), caller isolation,
  `approval_stale`, taint.
- TP-IN-01–05: gateway auth, stream accounting ±2 % (IN-02: provider continues, period rolls over,
  invoice twice: hold maximum until verified billing, settle billed usage once against the original
  period per request id), scopes, Hindsight validator, no substitution.
- TP-SC-01–11: pilot report; SC-02 1,000 profiles, store footprint within 10 % of §14.3;
  SLOs at 100 and 170 (pool CPU ≤ 85 %); burst ≤ 30 s; SC-07 node loss: turns `interrupted`, wake
  elsewhere ≤ 60 s; SC-08 `429`: uncertain billing holds the maximum, no automatic retry, one
  `model_busy`, no duplicate charge; IP and disk. TP-SC-09: leader CPU > 70 %, Oban wait p95 > 5 s
  or PostgreSQL CPU > 60 % at 170 opens a second-hub ADR before wave 3.
- TP-OP-01–07: install, air gap, egress, upgrade, rollback (OP-06: N−1 accepts expanded schema,
  unsupported mixes refused), restore.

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
wave 2, the rest on HA, pilot-dependent runs repeated before G4. 9. Zero lost or duplicate actions.

## 14.14 Decision records

ADR-0031, ADR-0009, ADR-0018, ADR-0024, ADR-0026–0029.
