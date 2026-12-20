# ADR-0029: Backup and restore topology

Status: accepted (20 December 2026).

Closes review **B09**: the hub and Oban live in one database with different schemas; Hindsight
lives in its own database with a defined consistent restore point or a reproducible source; the
backup includes the Git repository of governed pages, object versions and documented access to
decryption keys; retention is the setting `backup.retention`, not a promise of a number of days;
every restore is verified in isolation before traffic (deletions and revocations replayed, reads and
queues checked, no real outbound sends); RPO and RTO are defined and measured. Specification:
[13-operations-and-recovery.md](../spec/13-operations-and-recovery.md#136-backup-topology-closes-b09).

## Context

The earlier specification separated the hub, Oban and Hindsight databases, but its backup routine
saved one database and one bucket. The review found:

- a separate queue database breaks the atomicity of "state change plus job" that the outbox and the
  checkpoint resume rely on, and two independent restores can produce an approval without its
  resume job or the reverse;
- Hindsight had no defined restore point relative to the hub, so a restore could return memories
  that the hub had already forgotten, or lose memories the hub had acknowledged;
- governed pages exported to Git, object versions and decryption keys were not part of the backup;
- the retention period was stated as a fixed number of days, which is a promise the project cannot
  make for every company;
- nothing guaranteed that a restored system would not send old messages again, keep revoked access
  alive, or resurrect deleted personal data before anyone checked it.

[ADR-0004](0004-state-in-postgres.md) already put platform state in PostgreSQL;
[ADR-0020](0020-memory-layer.md) put memory in Hindsight and governed pages in the hub database
with a Git export; [ADR-0028](0028-workspace-snapshots-two-archives.md) made snapshot archives
immutable objects.

## Decision

1. **Hub and Oban share one database**, schemas `hub` and `oban`. The chart has no setting for a
   separate queue database. One PITR target restores both.
2. **Hindsight has its own database** with one of two restore methods:
   - **same cluster** (`hindsight.database.sameClusterAsHub: true`, default): one WAL stream, one
     PITR target, a consistent restore point;
   - **separate cluster**: the hub keeps a **memory journal** (accepted `retain`, `publish`,
     `promote`, `forget`, `erase`, with `journal_seq` and `Idempotency-Key`); each Hindsight backup
     carries a watermark; restore replays journal entries after the watermark. Forgotten content is
     cleared from the journal in the forget transaction.
3. **The backup covers the whole topology**: hub database (WAL + base backups), Hindsight database,
   bundled Keycloak database if used, the object store with **versioning required** in production,
   daily Git bundles of the governed pages repository, a **replay journal** of deletions,
   revocations and memory writes written continuously to `backup.target`, and the release
   configuration.
4. **Keys.** Backups contain wrapped data keys only. With a KMS, the restore identity needs a
   separate `unwrap` grant from the company's key administrator. With a `Secret` KEK, the operator
   escrows it outside the cluster (`kumoren keys escrow`). A KEK must not be destroyed while a
   backup within retention references it.
5. **Retention is `backup.retention`**, required, no default. It applies to WAL, base backups,
   non-current object versions, Git bundles and journal segments. The deletion and revocation logs
   are kept at least as long as the oldest backup. Shortening retention does not delete existing
   restore points until one old window has passed, unless explicitly confirmed and audited.
6. **Restore is isolated and verified before traffic.** One hub mode (`kumoren restore`) serves real
   restores and drills: no ingress, egress only to approved backup and object targets, KMS and IdP, Oban queues paused,
   cron off, outbound adapters in `record` mode; then PITR, Hindsight restore, key check, replay of
   deletions and revocations after the restore point, `IdpStatus` re-check of principals with
   offline grants or schedules, outbox reconciliation by operation key, and verification of reads,
   snapshots, Git, queues and zero real sends. Traffic opens only after an operator confirms the
   report.
7. **Drills are routine.** An automatic isolated drill runs on `backup.drill.schedule` (default
   monthly), before every major release, after a PostgreSQL major upgrade and after a change of
   backup target.
8. **RPO and RTO are measured.** Targets are settings (`backup.rpoTarget` 15 min,
   `backup.rtoTarget` 4 h by default). Each drill measures RPO from a heartbeat row written every
   minute and RTO from drill start to passed read verification; the admin screen shows measured
   values next to targets.
9. **Only the hub is an S3 client.** Separate identities by operation. Scope bucket actions to
   the installation bucket, restrict listings by prefix and object actions by key. Never pass
   S3 keys or signed S3 URLs to agent pods, jobs, browsers or installer clients.
   - Ordinary hub: `ListBucket` within the installation prefix, `GetBucketVersioning` on the
     bucket, `GetObject`, `PutObject`, `DeleteObject` and `AbortMultipartUpload` on owned keys.
     Deleting the current object is not physical erasure.
   - Isolated hub restore: `ListBucketVersions` and `GetObjectVersion` on the approved restore
     scope, not deletion. Select by version ID and verify against the restore manifest. Use a
     separate destination-scoped `PutObject` grant for isolated copies; never write to the source.
     Workspace delivery still uses ADR-0028.
   - Hub purge: `ListBucketVersions` and `DeleteObjectVersion` only for approved erasure targets.
     Check retention and holds, enumerate all pages, remove each eligible version and delete
     marker by ID, then list again. Audit and report blocked or residual versions; never claim
     completion from a missing current object.
   - Hub probe mode: ordinary and version operations needed by `PF-S3-02` only in a disposable
     test prefix, with bucket-level versioning inspection. No access to production object data.
     The probe role does not confer restore or purge privileges on the serving hub.

## Rejected alternatives

- **Separate Oban database.** Breaks transactional enqueue and doubles restore points.
- **Hindsight tables inside the hub database.** Hindsight is adopted unmodified and owns its schema
  and migrations; mixing schemas would couple upgrades and make Hindsight's own restore tooling
  unusable. The same-cluster method gives the same consistency without that coupling.
- **Rebuilding Hindsight only from conversations.** Not reproducible: extraction depends on model
  output, and conversations may be deleted under retention.
- **Fixed retention of N days.** Each company's legal and storage constraints differ; owner
  decision 5.
- **Restore straight into production traffic.** Old outbox entries would be sent, revoked grants
  would run background work and forgotten data would be readable until someone noticed.
- **Including the KEK in the backup.** A backup would then decrypt itself; anyone with the bucket
  could read the vault.

## Consequences

- PostgreSQL WAL archiving and object store versioning become install requirements in production
  (preflight `PF-DB-07`, `PF-S3-02`; postflight `PO-BAK-01`).
- The hub writes three extra streams: the memory journal, the deletion and revocation logs, and
  their journal segments in the backup target. Storage cost grows with write volume and retention.
- A drill needs a second namespace with quota and a key grant from the company's key administrator,
  both requested in the cluster-admin step.
- Conversations and approvals made after the restore point are lost in a restore; deletions and
  revocations are not.

## Verification

- `PF-S3-02` exercises two versions, historical read, deletion by version ID and empty relist
  (ADR-0032). Test restore and purge identities independently on authorised fixtures, including
  rejected cross-prefix access, restore deletion and purge content reads.
- A drill with an injected forget and principal revocation after the restore point shows both
  applied before the read checks (`DR-JR-01`, `DR-JR-02`).
- During a drill, egress counters to Mattermost, MCP upstreams and model endpoints stay at zero.
- With `sameClusterAsHub: false`, a drill replays the memory journal and `DR-HS-01` passes; deleting
  a journal segment makes it fail with `hindsight_journal_gap`.
- Removing the restore identity's KMS grant makes the drill fail with `kms_unwrap_denied`.
- An install without `backup.retention` is refused.
- Every drill report contains the measured RPO and RTO.
