# 13. Operations and recovery

Decision: [ADR-0029](../adr/0029-backup-and-restore-topology.md). Building blocks: [§3.2](03-components.md#32-full-provenance-table).

- No restore serves traffic before verification.
- Upgrade and rollback reuse [§12.8](12-installation.md#128-one-scenario-for-cli-and-helm); schemas go expand → migrate → contract.

## 13.3 Upgrade

- Hub version = chart `appVersion` + image digest. From `R−1` and listed minors only; `PF-UPG-01` refuses other paths and pending contract migrations.
- `kumoren upgrade` = `helm upgrade` sequence: (1) `kumoren upgrade --plan`: migrations, lock ≤
  `upgrade.maxLockMs` (2000 ms), new values, checks; evaluate the 13.4 barrier first. (2) Backup both databases, Git
  bundle; restore point `pre-upgrade-<R>` (WAL, Hindsight ID, deny head, object time, Keycloak);
  else `pre_upgrade_backup_failed`. (3) Preflight. (4) Expand only: never drop, rename, narrow.
  (5) Rolling hub: standby first; a candidate gets traffic and leadership only after its postflight
  ([ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md) epoch); single replica shows maintenance.
  (6) Resumable, idempotent Oban batches (`upgrade.migrateConcurrency` 2). (7) Postflight incl.
  [§12.7.3](12-installation.md#1273-idpstatus-disable-test). (8) Flags on. (9) Contract in `R+1`.
- Hindsight migrations pause memory writes, queued by `Idempotency-Key`; turns continue without
  recall (`memory.recall_skipped`) unless compatibility is unproven, then recall closes.
- Users: reconnect only after admission with live authority rechecked; dispatch pauses while
  fenced; background starts pass [§5.6](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check); agent pods are not restarted.
- Failures: preflight leaves `R−1`; lock timeout → `migration_lock_timeout`, old pods serve; failed
  postflight never admits traffic; batch discarded after `max_attempts` keeps flags off (screen shows batch and error; fix and resume, or 13.4); failed Hindsight migration keeps
  memory closed. Never roll back one database alone.
- PostgreSQL major (outside releases): fence writers, restore point, `PF-DB-*`, switch, postflight,
  drill; the old cluster stays read-only.

## 13.4 Rollback

- Before every step record one release-wide barrier (schemas, jobs, Hindsight, Keycloak, snapshot
  formats, deny history, fences). `kumoren rollback`, `helm rollback`, `--atomic` only for a proven
  compatible plan with no contract change; otherwise fix forward or restore `pre-upgrade-<R>` (13.8),
  report the loss interval; no old binary resumes. Test a failed postflight after each
  irreversible migration (also direct Helm): no old reader, traffic or dispatch.
- Compatible case: flags off first; values written under a flag are listed by `kumoren rollback --plan`; down-data migrations map to narrower scopes only; drain or
  pause new Oban queues, verify worker names and payload versions; block rollback if incompatible
  work cannot be isolated. Reruns pre/postflight.
- Rollback by restore replays restrictions, not post-point additions; report the loss interval
  and quarantine possible effects. A release unable to enforce the current deny format or replay
  barrier cannot serve.
- Runtime rollback: rollout to the previous pin ([§6.8.3](06-hermes-lifecycle.md#683-progress-and-rollback)),
  resume from hub checkpoints. Bundled Keycloak is never rewound alone; a restored token cannot
  open access without independent current evidence.

## 13.5 Secret and key rotation

- No downtime; audited (`key.rotated`, `secret.rotated`) by id only; old material removed only after
  a check uses the new one; after compromise rotate first. `kumoren keys rotate <name>` drives
  hub-controlled rotations; external credentials rotate in company systems, then a Helm upgrade.
- KEK (`vault.kekProvider=kms` or `secret`) yearly via `VaultRewrap`; kept for unwrap while 13.6.5 requires. Turn signing key 30 days,
  old key dropped after the longest §5 turn-token lifetime; compromise: no overlap,
  `kumoren keys rotate turn-signing --revoke-old`, revocation journaled first (`token_expired`).
- DB passwords via roles `kumoren_a`/`kumoren_b`; object-store identities one at a time; backup keys
  checked by `kumoren backup check` and `PO-BAK-01`; OIDC failures `oidc_client_auth_failed`, at most one
  failed login per user; `IdpStatus` adapter credential saved only after a status call on a known
  active principal, a failed save keeps the old one; certificates at lifetime − 30 days,
  compromise bypasses overlap and fences old clients at once; Mattermost adapter reloads within 1 minute.

## 13.6 Backup topology (closes B09)

Hub and Oban: WAL + base backup (`backup.schedule` daily), PITR. Hindsight and bundled Keycloak:
own databases, same cluster and cut. Bucket versioning (`PF-S3-02`). Daily `git bundle create --all` to `backup.target/git/`. Deny journal: latest
head, not PITR. Config copied to `backup.target/config/` per release. Keys never in backups. Not backed up: agent pods, metrics.

### 13.6.2 Hub and Oban in one database

No separate queue database; `PF-DB-03` checks both schemas. One `Ecto.Multi` covers domain writes,
outbox and `Oban.insert`. Workers decode `Dynamic` to `Result`; redelivery rechecks operation key,
epoch, grant and checkpoint and never authorizes a send alone.

### 13.6.3 Hindsight: consistent restore point or reproducible source

Start with `hindsight.database.sameClusterAsHub=true` (`sameClusterAsHub=true`: one cut). Restore one cluster to `T`, verify against the hub inventory, hide orphans, never promote a
queued retain to saved, apply 13.6.6 first. Never run inference, consolidation or callbacks to
pass a drill. `sameClusterAsHub=false` needs all of (`DR-HS-01`):
- `journal_seq` allocated under the same locked counter as the commit, not a gap-prone sequence.
- Per-entry receipts in the same provider snapshot (callback, enqueue or watermark is not
  proof); prefix `p` = every position through `p` accounted for; an ACK for `n+1` without `n`
  cannot advance past `n−1`.
- Snapshot ≤ `T` compared against `J(T)`, never wall clocks or LSNs; ordered replay of
  `(p, J(T)]`. Else `hindsight_journal_gap`; no stale-memory waiver.

### 13.6.4 Object versions and Git of governed pages

Restore by pinned version ID and both digests (`GetObjectVersion`); never latest. Erased versions
stay absent. Stage verified bytes in the hub, never in an agent pod. Views are ACL-filtered and
signed before wake; originals never cross the view boundary. Purge deletes every version by ID
until absence is proved; on error keep access blocked, audit, retry within bounds, escalate;
never report a partial purge as complete; never purge backup or journal under that role. Git is
rebuilt from the database up to `T`; later objects are orphans, deleted by GC only after `backup.retention`.

### 13.6.5 Access to decryption keys

- KMS: separate restore-identity `unwrap` on every retained KEK, else `kms_unwrap_denied`.
- Secret provider: `kumoren keys escrow` outside the cluster; missing or stale escrow for any
  required KEK blocks upgrade and activation of a new KEK.
- Destroy a KEK only when no row, backup or WAL references it; unknown inventory blocks disable
  and destruction; test two backups spanning rewrap. `kumoren keys status` lists them.

### 13.6.6 Deny journal and protected head

- Outside the primary cluster and its rollback, credential and failure domains: durable
  conditional append, linearizable rollback-protected head `(installation, generation, sequence,
  digest)` under separate administration; chain authenticated from a trusted genesis or sealed
  checkpoint; independent quorum-backed service; no asynchronous fallback. API `readHead`,
  `readRange`, `append(expectedHead,eventId,bodyDigest,body)`: same receipt on exact replay,
  conflict on changed body or stale parent.
- Holds forgets, revocations, narrowings and key revocations (`DR-JR-03`), IDs only.
- ACK only after durable quorum commit and local apply; uncertain commit keeps a durable pending
  fence until the same ID resolves; never delete a deny. No serving, restore or archive identity
  may reset/truncate the log or replace pins; neither retention override nor restore resets the head.
- Every serving instance proves its applied prefix current at admission, incl. restart and failover.
- Restore replays through the current head; rollback, fork or missing suffix fails. `PO-HEAD-01`
  races siblings, drops a commit reply, loses the primary site, partitions a minority and replays
  a stale head: one successor, same receipt on retry, no stale admission.
- Moving the authority: fence writers, transfer the verified prefix, bind the new generation to
  the old final digest, invalidate the old writer before reopening.

## 13.7 Retention

`backup.retention` is required, has no default and is never stated in days (`30d`, `12w`). Covers
WAL, base backups, object versions, Git bundles, journal archives. Shortening waits one old window
unless `--apply-now` (audited). Oldest base kept is the newest older than the window (PITR covers
it). Keep deny proof through the last dependent backup, clone or legal hold; never expire a replay
barrier while its source can be redelivered. Screen 20 flags a missing lifecycle rule; the
privacy notice states the retention. Erasure never edits backups. `audit.retention`, `snapshot.keep_*` are separate.

## 13.8 Restore

1. Isolate (`isolation=true`): no ingress, queues, cron, adapters; default-deny egress; fence old senders; new incarnation.
2. PITR hub and Oban to `T`. 3. Stage Hindsight. 4. Verify keys.
5. Apply 13.6.6, then 13.6.3/13.6.4; report the loss window; unknown is never zero.
6. Recheck `IdpStatus` and groups (§5.7.1). 7. Install the replay barrier. 8. Verify 13.9.
9. Real restore only: under an admission fence compare current head and barrier with the verified
   report (changed → repeat 5–8); operator confirms; open in `revocation`, `default`, `background`,
   `compute` order; missed slots never fire; opening traffic does not release quarantined work.

Steps 1–8: no live purge, model call, send, source mutation or production worker. A drill never
fences production or performs cutover.

Replay barrier: default deny by source and scope for `(T, last possible old dispatch]` over durable
work, time/orchestration triggers, incoming events and alternate senders. Invalidate `once`
approvals; uncertain dispatch is `unknown`, `needs_human`, `needs_review`, with a persisted
incident record even with no operation row; an operator cannot waive missing proof. Retain the
maximum §10 charge; freeze spending if reservation or payer is missing. Stop pilot sends at ≥ 4 h,
ticket at ≥ 24 h; unknown age = thresholds met. A revoked viewer gets no args or results; restored
rights do not trigger retry. Resend needs proof of non-execution and exclusion of late acceptance,
fresh `mutations:authorize` ([§4.14](04-planes-and-contracts.md)); neither a timeout nor key
retention expiry makes a new send safe.

## 13.9 Isolated restore drill

- `backup.drill.schedule` monthly, before majors, after PostgreSQL major or `backup.target` change;
  `POST /api/v1/admin/restore-drills` or `kumoren restore --drill`.
- Two legs into `backup.drill.namespace`: `T = start − backup.rpoTarget/2` and the latest cut;
  steps 1–8 only; no agent pods; quota checked first and fails rather than truncate the drill.
  Missing coverage of `T` fails; never substitute a newer cut; inject WAL newer than `T`.
- Checks (any failure fails the drill): DR-DB-01/02, DR-HS-01, DR-JR-01/02, DR-ID-01,
  DR-KEY-02, DR-RD-01, DR-Q-01/02, and:
  - `DR-DB-02`: validate timeline and actual stop LSN per leg; RPO only by §13.10, never from a heartbeat.
  - DR-JR-01: 20 examples (all if fewer) across recall, search, knowledge and purged versions stay hidden.
  - DR-KEY-01: hide an older key; restore must fail.
  - DR-RD-02: up to 20 non-erased agents; overwritten fixture recovered by version ID.
  - DR-RD-03: newest eligible Git bundle ≤ `T` passes `git bundle verify`, head matches pages at ≤ `T`; a newer export is ignored.
  - DR-OUT-01: counters first detect a labelled blocked probe; zero sends (`record` lists them);
    missing telemetry fails.
  - DR-RTO-01: measured through all gates.
- Report: `GET /api/v1/admin/restore-drills/{drill_id}/report`, stored in `backup.target/drills/`.
- States `queued` → `provisioning` → `restoring` → `replaying` → `verifying` → `passed`/`failed` →
  `teardown_pending` → `torn_down`. One at a time (`409 conflict`); no green report or reuse until
  all copies, credentials and volumes are gone; never unlock by timeout alone. Alert after 2 ×
  schedule without a pass.

## 13.10 RPO and RTO

RPO = `T_incident − T_restored` (drill: incident = drill start); missing evidence or inconsistent
clocks fail measurement; never report negative loss. RTO ends at verification, excludes decision
and secret-retrieval time (reported separately). Defaults: `backup.rpoTarget` 15 min
(`backup.walArchiveTimeoutSeconds` 300), `backup.rtoTarget` 4 h; Hindsight = hub RPO; Git 24 h
for the bundle; sync standby RPO 0 for primary failure; denies and overwrites RPO 0. Two
consecutive misses turn screen 20 red; capacity planning must add base backups or restore throughput.

## 13.11 Incident runbooks

Runbooks give symptom, signal, action; incidents are audited. Never disable OIDC checks, allow on
`IdpStatus` error (background starts defer up to `background.idpDeferMax`, then fail), delete jobs
or bypass a tombstone by copying old rows.
- Login (signals: `oidc_*` errors, `PF-IDP-*`): `kumoren preflight --only idp`. `IdpStatus` errors: watch
  `background.deferred`. WAL age > 2 × timeout: do not shorten retention until a drill passes.
- Wake failures: `PO-STOR-01`, `PO-RTC-01`, `PF-K8S-04`. Hindsight `memory_unavailable` queues retains.
- Leader flapping: verify idle limits, fence old senders; an epoch cannot retract claims.
- DB primary lost: verify fencing, deny head and lossless promotion before resuming.
- Leaks rotate first. Cluster loss and duplicates use 13.8; fixing the cause does not resolve earlier effects.

## 13.12 Acceptance

1. One PITR restores `hub` and `oban`; `PF-DB-03` rejects a split queue.
2. Split Hindsight is rejected without 13.6.3 proofs.
3. No `backup.retention` refuses the install.
4. Drill fails with `kms_unwrap_denied`, passes after grant.
5. Post-point forgets and revocations apply before reads; drill egress is zero.
6. Drills report RPO and RTO; screen 20 shows measured values next to targets; rotations need no
   downtime; R−1 rollback only under 13.4.
8. Backup covers hub DB, Hindsight, versioned bucket, Git, deny journal, head and configuration
   (`backup.target/config/` per upgrade); the drill checks each.
7. Every runbook row runs once in an HA game day before v1.

### Failure fixtures for AT-B09

- Recipient in a separate database outside PITR; counters preserved.
- DR-JR-01/02: crash around publication and ACK; last body missing, replayed older head, wrong
  installation, concurrent append, unavailable head → zero disclosures or authorizations under a revoked right.
- DR-Q-02: lost reply, redelivery; one initial effect, zero extra sends, no second charge, no
  Engine resume; negative control; 4 h/24 h thresholds hit at restart and PITR.
- DR-HS-01: delayed `n` with acknowledged `n+1` in both directions, missing deletion, snapshot newer than `T`.
- DR-RD-02: missing archive version; time and count bytes for a successful version-pinned pair.
All fail closed.
