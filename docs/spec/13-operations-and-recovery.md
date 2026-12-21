# 13. Operations and recovery

Decision: [ADR-0029](../adr/0029-backup-and-restore-topology.md). Building blocks: [§3.2](03-components.md#32-full-provenance-table).

- No restore serves traffic before verification.
- Upgrade and rollback reuse [§12.8](12-installation.md#128-one-scenario-for-cli-and-helm); schemas go expand → migrate → contract.

## 13.3 Upgrade

- From `R−1` and listed minors only; `PF-UPG-01` refuses other paths and pending contract migrations.
- `kumoren upgrade` = `helm upgrade` sequence: (1) `--plan`: migrations, lock ≤ `upgrade.maxLockMs`
  (2000), new values, checks; evaluate the 13.4 barrier first. (2) Backup both databases, Git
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
  postflight never admits traffic; discarded batch keeps flags off; failed Hindsight migration keeps
  memory closed. Never roll back one database alone.
- PostgreSQL major (outside releases): fence writers, restore point, `PF-DB-*`, switch, postflight,
  drill; the old cluster stays read-only.

## 13.4 Rollback

- Before every step record one release-wide barrier (schemas, jobs, Hindsight, Keycloak, snapshot
  formats, deny history, fences). `kumoren rollback`, `helm rollback`, `--atomic` only for a proven
  compatible plan with no contract change; otherwise fix forward or restore `pre-upgrade-<R>` (13.8),
  report the loss interval; no old binary resumes.
- Compatible case: flags off first; down-data migrations map to narrower scopes only; drain or
  pause new Oban queues, verify worker names and payload versions. Reruns pre/postflight.
- Runtime rollback: rollout to the previous pin ([§6.8.3](06-hermes-lifecycle.md#683-progress-and-rollback)),
  resume from hub checkpoints. Bundled Keycloak is never rewound alone.

## 13.5 Secret and key rotation

- No downtime; audited (`key.rotated`, `secret.rotated`) by id only; old material removed only after
  a check uses the new one; after compromise rotate first.
- KEK yearly via `VaultRewrap`; kept for unwrap while 13.6.5 requires. Turn signing key 30 days;
  compromise: `kumoren keys rotate turn-signing --revoke-old`, revocation journaled first (`token_expired`).
- DB passwords via roles `kumoren_a`/`kumoren_b`; object-store identities one at a time; backup keys
  checked by `kumoren backup check` and `PO-BAK-01`; OIDC failures `oidc_client_auth_failed`;
  certificates at lifetime − 30 days; Mattermost reload ≤ 1 min.

## 13.6 Backup topology (closes B09)

Hub and Oban: WAL + base backup (`backup.schedule` daily), PITR. Hindsight and bundled Keycloak:
own databases, same cluster and cut. Bucket versioning (`PF-S3-02`). Daily `git bundle create --all`. Deny journal: latest
head, not PITR. Config per release. Keys never in backups. Not backed up: agent pods, metrics.

### 13.6.2 Hub and Oban in one database

No separate queue database; `PF-DB-03` checks both schemas. One `Ecto.Multi` covers domain writes,
outbox and `Oban.insert`. Workers decode `Dynamic` to `Result`; redelivery rechecks operation key,
epoch, grant and checkpoint and never authorizes a send alone.

### 13.6.3 Hindsight: consistent restore point or reproducible source

Restore one cluster to `T`, verify against the hub inventory, hide orphans, apply 13.6.6 first, no
inference. `sameClusterAsHub=false` needs a gap-free `journal_seq`, per-entry receipts, prefix `p`
and ordered replay of `(p, J(T)]`; else `hindsight_journal_gap`.

### 13.6.4 Object versions and Git of governed pages

Restore by pinned version ID and both digests (`GetObjectVersion`); never latest. Erased versions
stay absent. Views are ACL-filtered and signed before wake. Purge deletes every version by ID until
absence is proved. Git is rebuilt from the database up to `T`; later objects are orphans.

### 13.6.5 Access to decryption keys

- KMS: separate restore-identity `unwrap` on every retained KEK, else `kms_unwrap_denied`.
- Secret provider: `kumoren keys escrow` outside the cluster; stale escrow blocks upgrade.
- Destroy a KEK only when no row, backup or WAL references it; `kumoren keys status` lists them.

### 13.6.6 Deny journal and protected head

- Outside the primary cluster: conditional append, linearizable rollback-protected head
  `(installation, generation, sequence, digest)`; API `readHead`, `readRange`, `append`.
- Holds forgets, revocations, narrowings and key revocations (`DR-JR-03`), IDs only.
- ACK only after publication and local apply; uncertain commits keep a fence; never delete a deny.
- Restore replays through the current head; rollback, fork or missing suffix fails. `PO-HEAD-01` proves it.

## 13.7 Retention

`backup.retention` is required, has no default and is never stated in days (`30d`, `12w`). Covers
WAL, base backups, object versions, Git bundles, journal archives. Shortening waits one old window
unless `--apply-now` (audited). Erasure never edits backups. `audit.retention`, `snapshot.keep_*` are separate.

## 13.8 Restore

1. Isolate (`isolation=true`): no ingress, queues, cron, adapters; default-deny egress; fence old senders; new incarnation.
2. PITR hub and Oban to `T`. 3. Stage Hindsight. 4. Verify keys.
5. Apply 13.6.6, then 13.6.3/13.6.4; report the loss window; unknown is never zero.
6. Recheck `IdpStatus` and groups (§5.7.1). 7. Install the replay barrier. 8. Verify 13.9.
9. Real restore only: open in `revocation`, `default`, `background`, `compute` order; missed slots never fire.

Replay barrier: default deny by source and scope for `(T, last possible old dispatch]`. Invalidate
`once` approvals; uncertain dispatch is `unknown`, `needs_human`, `needs_review`. Stop pilot
sends at ≥ 4 h, ticket at ≥ 24 h. Resend needs proof of non-execution, fresh `mutations:authorize` ([§4.14](04-planes-and-contracts.md)).

## 13.9 Isolated restore drill

- `backup.drill.schedule` monthly, before majors, after PostgreSQL major or `backup.target` change;
  `POST /api/v1/admin/restore-drills` or `kumoren restore --drill`.
- Two legs into `backup.drill.namespace`: `T = start − backup.rpoTarget/2` and the latest cut;
  steps 1–8 only; no agent pods; quota checked first.
- Checks: DR-DB-01/02, DR-HS-01, DR-JR-01/02, DR-ID-01, DR-KEY-01/02, DR-RD-01/02/03, DR-Q-01/02,
  DR-OUT-01 (zero sends; `record` lists them), DR-RTO-01. Any failure fails the drill.
- Report: `GET /api/v1/admin/restore-drills/{drill_id}/report`, stored in `backup.target/drills/`.
- States `queued` → `provisioning` → `restoring` → `replaying` → `verifying` → `passed`/`failed` →
  `teardown_pending` → `torn_down`. One at a time (`409 conflict`). Alert after 2 × schedule without a pass.

## 13.10 RPO and RTO

RPO = `T_incident − T_restored`; RTO ends at verification. Defaults: `backup.rpoTarget` 15 min
(`backup.walArchiveTimeoutSeconds` 300), `backup.rtoTarget` 4 h; denies and overwrites RPO 0.
Two consecutive misses turn screen 20 red.

## 13.11 Incident runbooks

Runbooks give symptom, signal, action; incidents are audited. Never disable OIDC checks, allow on `IdpStatus` error,
delete jobs or bypass tombstones. Login `kumoren preflight --only idp`; WAL age > 2 × timeout;
wake failures `PO-STOR-01`, `PO-RTC-01`, `PF-K8S-04`; Hindsight `memory_unavailable` queues retains;
leaks rotate first; database or cluster loss and duplicates use 13.8.

## 13.12 Acceptance

1. One PITR restores `hub` and `oban`; `PF-DB-03` rejects a split queue.
2. Split Hindsight is rejected without 13.6.3 proofs.
3. No `backup.retention` refuses the install.
4. Drill fails with `kms_unwrap_denied`, passes after grant.
5. Post-point forgets and revocations apply before reads; drill egress is zero.
6. Drills report RPO and RTO; rotations need no downtime; R−1 rollback only under 13.4.
7. Every runbook row runs once in an HA game day before v1.

### Failure fixtures for AT-B09

Recipient counters live outside PITR. DR-JR-01/02: crash around publication and ACK, stale head.
DR-Q-02: lost reply, redelivery, 4 h/24 h thresholds. DR-HS-01: delayed `n`, acknowledged `n+1`.
DR-RD-02: missing archive version. All fail closed.
