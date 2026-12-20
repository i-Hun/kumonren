# 13. Operations and recovery

Purpose. This chapter specifies how an operator keeps a Kumoren installation running: upgrade and
rollback, rotation of secrets and keys, backup of every stateful part, restore, and the isolated
restore drill that proves a restore works before it carries traffic. It defines and measures the
recovery point objective (RPO) and the recovery time objective (RTO), and ends with incident
runbooks. Together with [ADR-0029](../adr/0029-backup-and-restore-topology.md), the chapter closes
review **B09**.

## 13.1 Building blocks and provenance

| Building block | Provenance |
|---|---|
| PostgreSQL (continuous WAL archiving, point-in-time recovery) | PostgreSQL — adopt — https://github.com/postgres/postgres |
| CloudNativePG (bundled database, backups and recovery of the bundled cluster) | CloudNativePG — adopt — https://github.com/cloudnative-pg/cloudnative-pg |
| Barman (bundled WAL and base backup tooling; hub handles storage transport, §11.8) | Barman — adopt — https://github.com/EnterpriseDB/barman |
| Oban (OSS job delivery in the `oban` schema of the hub database) | Oban — adopt — https://github.com/oban-bg/oban |
| Hindsight (memory banks, own database) | Hindsight — adopt — https://github.com/vectorize-io/hindsight |
| Git (bundles of the governed pages repository) | Git — adopt — https://github.com/git/git |
| Helm (upgrade, rollback, hooks) | Helm — adopt — https://github.com/helm/helm |
| Vault envelope encryption | own implementation under chapter 5; historical comparison only: Cloak — https://github.com/danielberkompas/cloak |
| Replay journal, restore runner, drill runner, `kumoren backup`, `kumoren restore`, `kumoren keys` | own, no reference |
| Outbound `record` mode of channel and tool adapters | own, no reference ([12-installation.md](12-installation.md#129-compose-profiles-single-node)) |

Backup products of other platforms are compared in [../references.md](../references.md) and are
not repeated here.

## 13.2 Principles

1. **One transactional database for the hub and its queue.** The hub tables live in the schema
   `hub` and Oban in the schema `oban` of **one** PostgreSQL database. One point-in-time recovery
   therefore restores the hub state and its queue together, and a job enqueued in the same
   transaction as a state change is never restored without that change (or the other way round).
   This is also what makes the outbox and job atomicity of
   [04-planes-and-contracts.md](04-planes-and-contracts.md) hold after a restore.
2. **Hindsight is separate and restored to a declared point.** Hindsight has its own database. Its
   restore point is either the same as the hub's (when both databases are in one PostgreSQL cluster
   and share one WAL stream) or a reproducible state: an older Hindsight backup brought forward by
   replaying the hub's memory journal (13.6.3).
3. **A backup is the whole topology, not one database and one bucket.** It contains the hub
   database, the Hindsight database, the object store with object versions, the Git repository of
   governed pages, the replay journal, and a documented path to the decryption keys (13.6).
4. **Retention is a setting.** `backup.retention` has no default and no promise of a number of
   days. The installer refuses to start without it (owner decision 5; 13.7).
5. **No restore serves traffic before it is verified.** Every restore, drill or real, runs
   behind the same gate: deletions and revocations replayed, reads checked, queues checked, no real
   outbound sends. Only then does the operator open traffic (13.8, 13.9).
6. **RPO and RTO are numbers that are measured.** Targets are settings; every drill measures both
   and the admin screen shows the measured values next to the targets (13.10).
7. **Upgrade and rollback are one release scenario.** They use the install scenario of
   [12-installation.md](12-installation.md#128-one-scenario-for-cli-and-helm) with the same
   preflight and postflight checks. Schema changes follow expand → migrate → contract, so the
   previous release can run against the expanded schema.

## 13.3 Upgrade

### 13.3.1 Supported paths

A release is identified by its version `R` and the digests of its images. Upgrade is supported from
`R−1` (the previous minor) and from earlier minors of the same major that the release notes list.
Preflight check `PF-UPG-01` refuses other paths and refuses an upgrade while a contract migration of
an older release is still pending. Skipping a release means running the intermediate upgrades.

| Component | Upgraded by | Version source | Schema changes |
|---|---|---|---|
| Hub (API, UI, leader, scheduler, executors) | Helm release | chart `appVersion`, image digest | `hub` and `oban` schemas, expand → migrate → contract |
| Oban | inside the hub release | thin Elixir bridge `mix.lock`, Gleam `manifest.toml` | Oban migrations run in the expand step |
| Hindsight and the Kumoren validator extension | Helm release (subchart) | pinned image digest | Hindsight's own migrations, run by a separate pre-upgrade job after a Hindsight backup |
| Model gateway, MCP gateway, egress proxy | Helm release | pinned image digests | none (configuration only) |
| Agent runtime image | runtime rollout, not Helm | registry pin per team ([06-hermes-lifecycle.md](06-hermes-lifecycle.md#68-runtime-rollout)) | `home_format` of snapshots |
| Bundled CloudNativePG cluster | cluster-admin step for the operator; Helm for the `Cluster` resource | operator version | PostgreSQL minor upgrades by CloudNativePG; major upgrades are a separate procedure (13.3.5) |
| Bundled Keycloak | Helm release | pinned image digest | Keycloak's own migrations |

### 13.3.2 Upgrade sequence

The CLI `kumoren upgrade` and `helm upgrade` run the same sequence; the CLI only adds a readable
report.

1. **Plan.** The operator reads the release notes (breaking settings, migrations, new checks) and
   runs `kumoren upgrade --plan`. The plan lists the expand migrations, whether they are online
   (no exclusive lock longer than `upgrade.maxLockMs`, default 2000 ms), new required values and
   the checks that will run.
2. **Pre-upgrade backup.** The `pre-upgrade` hook asks for a fresh base backup of the hub database
   and of the Hindsight database, waits until the WAL position of the backup is archived, writes a
   Git bundle of the governed pages repository, and records a **restore point** named
   `pre-upgrade-<R>` with the WAL position, the Hindsight backup id, the journal sequence and the
   object store time. The upgrade stops with `pre_upgrade_backup_failed` when any part fails.
3. **Preflight.** Every preflight check of [12-installation.md](12-installation.md#126-preflight-external-before-install)
   runs again, because the IdP, CA, DNS, S3 or database may have changed since the last run.
4. **Expand.** The migration job applies expand migrations only: new tables, new nullable columns,
   new indexes built concurrently, new enum values guarded by a feature flag that stays off, new
   Oban queues. Expand migrations never drop, rename or narrow anything.
5. **Rolling hub.** Replace the standby first. Keep the old leader serving and the
   healthy candidate off public routing and out of leadership contention until postflight
   passes for its digest. The chart stages the second replacement separately, so Helm need
   not wait for it to run the hook. Pod readiness checks schema and health only (see
   [12-installation.md](12-installation.md#1272-gate)). After step 7, leadership moves by the epoch protocol of
   [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md): an old leader that loses its lease
   cannot commit a mutation, because every mutation checks the epoch. Check the new epoch, switch traffic and replace the former leader as standby. On single-replica installs show maintenance until admission. Web sessions reconnect to the
   new pods; the UI SSE stream resyncs by cursor without re-sending an approval ([chapter 17](17-web-ui.md#1754-reconnect-without-re-sending-an-approval)).
6. **Migrate.** Data migrations run as Oban jobs in batches (`migrate` queue, at most
   `upgrade.migrateConcurrency` batches, default 2), resumable and idempotent. Their progress is on
   the admin screen. The old release can still read and write during this phase.
7. **Postflight.** Every postflight check runs again, including the probe PVC with the configured
   StorageClass, the probe pods with the configured RuntimeClass, the bundled Keycloak check (if
   enabled) and the `IdpStatus` disable test as required by
   [12-installation.md](12-installation.md#1273-idpstatus-disable-test).
8. **Enable features.** Feature flags of the new release are switched on after postflight is
   green and the migrate phase reports done.
9. **Contract** happens in release `R+1` at the earliest: the next upgrade drops what `R` stopped
   using. Until then rollback to `R−1` stays possible without a restore.

Hindsight upgrades follow the same order with one difference: Hindsight migrations are not
guaranteed to be expand-only, so the hub pauses memory writes (retain, publish, forget purge)
during the Hindsight migration job and queues them in Oban by `Idempotency-Key`. Recall is served
from the old pods until the job ends; if recall is unavailable, turns continue without recall
(`memory.recall_skipped`, [08-memory-and-knowledge.md](08-memory-and-knowledge.md#814-failure-modes)).

### 13.3.3 What users see

- Running turns continue. A turn whose hub pod is replaced resumes through the internal turn API
  on another pod; the turn token is reissued at the next heartbeat.
- The UI shows a banner "upgrade in progress" for platform admins only. Users see nothing unless a
  feature is gated, in which case it appears after step 8.
- Background work, schedules and job continuations keep running. A background start during the
  upgrade still passes the background start check of
  [05-identity-and-security.md](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check).
- Agent pods are not restarted by a hub upgrade. The runtime image changes only through runtime
  rollout.

### 13.3.4 Upgrade failure modes

| Failure | Detection | Behaviour |
|---|---|---|
| Preflight fails | install error code from [12-installation.md](12-installation.md#1211-install-error-catalogue) | nothing changes; the release stays on `R−1` |
| Expand migration exceeds `upgrade.maxLockMs` | migration job lock timeout | the migration is rolled back in its transaction; the upgrade stops with `migration_lock_timeout`; old pods keep serving |
| New hub pod fails postflight | gate red for the new digest | the candidate may be Ready but never admits traffic; Helm `--atomic` (CLI default) rolls back the release; expand migrations stay, which `R−1` tolerates |
| Data migration batch fails repeatedly | Oban job discarded after `max_attempts` | feature flags stay off; the admin screen shows the batch and error; the operator fixes and resumes, or rolls back (13.4) |
| Hindsight migration fails | job exit code | memory writes stay queued; recall continues from old pods if possible; the operator rolls back Hindsight to its pre-upgrade restore point and replays the journal (13.6.3) |

### 13.3.5 PostgreSQL major upgrade

A PostgreSQL major upgrade is not part of a Kumoren release. For the bundled cluster, the operator
uses the CloudNativePG procedure (new cluster from a backup or an import, then switch
`database.url`). For an external database, the company's DBA owns it. In both cases: take a
restore point first, run preflight against the new server (`PF-DB-*` checks verify version,
extensions and roles), switch the URLs with a Helm upgrade, run postflight, then run a restore
drill from a backup taken on the new server before deleting the old one.

## 13.4 Rollback

### 13.4.1 Application rollback

Rollback of the hub release from `R` to `R−1` is `kumoren rollback` or `helm rollback`. It is
allowed while the database has no contract migration of `R` applied, which is always the case
until the upgrade to `R+1`. The previous release runs against the expanded schema because:

- `R−1` ignores columns and tables it does not know;
- new enum values are written only behind feature flags, which rollback turns off first; rows with
  such values written while the flag was on are listed by `kumoren rollback --plan` and handled by
  a down-data migration shipped with `R` (for example, a new approval scope is mapped back to the
  closest narrower scope, never a wider one);
- drain new Oban queues or keep them paused on every node before rollback. Verify worker names
  and payload versions against the target release, including scheduled and retryable jobs. Block
  rollback if incompatible work cannot be isolated; do not rely on unknown workers being skipped.

Rollback runs the same preflight and postflight as an upgrade. The rollback report lists the
feature flags turned off and the down-data migrations applied.

### 13.4.2 Rollback by restore

When rollback without restore is not possible (a contract migration has been applied, a data
migration corrupted data, or a Hindsight migration is irreversible), the operator restores to the
`pre-upgrade-<R>` restore point with the procedure of 13.8. Everything written after that point is
recovered only through the replay journal (deletions, revocations, memory writes); conversations
and approvals made after the point are lost and the rollback report states the time window. This is
the most expensive path, which is why contract migrations wait for the next release.

### 13.4.3 Runtime and component rollback

- **Agent runtime image:** rollback is a runtime rollout to the previous pin
  ([06-hermes-lifecycle.md](06-hermes-lifecycle.md#683-progress-and-rollback)). Apply 6.8.4 to a
  newer Kumoren Engine home format. Rebuild disposable SQLite `state.db` locally, render trusted
  `config.yaml` read-only at `KUMOREN_HOME=/home/agent/.kumoren` and resume from hub checkpoints,
  never from a restored cache or a different engine.
- **Gateways and the egress proxy:** Helm rollback of their digests; no state.
- **Bundled Keycloak:** Keycloak does not support downgrade of its database. Rollback of a Keycloak
  version means restoring its database from the pre-upgrade backup. Keycloak data is in its own
  database in the same bundled cluster and is part of the backup (13.6.1).

## 13.5 Secret and key rotation

Every secret has an owner, a rotation trigger and a procedure that does not stop the service. All
rotations are audited (`key.rotated`, `secret.rotated`) and shown on the admin screen with the date
of the last rotation. `kumoren keys rotate <name>` drives the rotations that the hub controls;
external credentials are rotated in the company's systems and then re-applied by a Helm upgrade or
the external secret operator the company uses.

| Secret | Where it lives | Trigger | Procedure | Effect on users |
|---|---|---|---|---|
| Key encryption key (KEK) | company KMS (`vault.kekProvider=kms`) or a Kubernetes `Secret` (`secret`) | yearly, or suspected compromise | add a new KEK id; new rows use it; the Oban job `VaultRewrap` rewraps data keys in batches; remove the old KEK after the job reports zero rows ([05-identity-and-security.md](05-identity-and-security.md#5112-envelope-encryption)) | none. **The old KEK must stay usable for restore as long as any backup within `backup.retention` contains rows wrapped with it** (13.6.5) |
| Turn token signing key (ES256) | vault | every 30 days; immediately on compromise | publish the new key in JWKS next to the old one; sign with the new key; drop the old key after the longest turn token lifetime. On compromise: `kumoren keys rotate turn-signing --revoke-old` | normal: none. Compromise: running turns get `token_expired` and re-fetch a token |
| Database passwords | Kubernetes `Secret` (`database.passwordSecret`) | per company policy | create a second role password (PostgreSQL supports one password per role, so rotation uses two login roles, `kumoren_a` and `kumoren_b`, members of one owner role); switch the `Secret`; rolling restart of the hub; drop the old password | none (rolling) |
| Object store identities | separate `objectStore` Secret references (11.8, 12.5) | per company policy or exposure | rotate one identity at a time; repeat policy checks and scoped probes, verify the replacement in its workload before retiring the old key | none; never substitute the serving identity for restore or purge |
| Backup target keys | `objectStore.backupSecret` in the isolated hub writer only | per company policy | rotate as above; `kumoren backup check` verifies new WAL via independent restore read-back; database pods use mTLS, not storage keys | none; a gap in archiving is detected by `PO-BAK-01` and the WAL age alert |
| OIDC client secret | Kubernetes `Secret` (`idp.clientSecretRef`) | per company policy | the IdP allows two client secrets during rotation where supported; otherwise update during a short window; web logins in the window fail with `oidc_client_auth_failed` and retry | at most one failed login per user in the window |
| `IdpStatus` adapter credential | vault | per company policy | update through the admin screen; the hub runs the adapter's status call on a known active principal before saving | none; a failed save keeps the old credential |
| Model provider keys | model gateway `Secret` | per provider policy | update the `Secret`; the gateway reloads; the probe of API capabilities runs again ([10-models-and-compute.md](10-models-and-compute.md)) | requests in flight finish with the old key |
| Mattermost bot token, action secret | vault | per company policy; on leak | rotate in Mattermost; update in the vault; the adapter reloads within 1 minute | cards answered from Mattermost during reload fail and can be answered again |
| Gateway service tokens and mTLS certificates | Kubernetes `Secret`, issued by the chart's internal CA or the company CA | certificate lifetime minus 30 days | issue new certificates; both old and new CA trusted during overlap; restart gateways | none |
| Pod credentials | issued per wake | every wake | automatic | none |
| Tool connection refresh tokens | vault | revocation; upstream expiry | user reconnects | user sees "reconnect" on the tool |

Rotation rules:

1. A rotation never deletes the old material before the new one is verified by a check that uses
   it (a status call, a signed and verified token, a WAL segment archived with the new key).
2. KEK ids, signing key ids and certificate serials are recorded in the audit stream, never the
   material itself.
3. After a suspected compromise, the operator rotates first and investigates after; the audit stream
   can be filtered by key id.
4. The restore drill (13.9) unwraps at least one data key for every KEK id still referenced by a
   backup within `backup.retention`. A KEK that fails this check must not be destroyed.

## 13.6 Backup topology (closes B09)

### 13.6.1 What is backed up

| Part | Content | Method | Restore point | Kept for |
|---|---|---|---|---|
| Hub database, schema `hub` | principals, teams, grants, registry, conversations, approvals, checkpoints, audit, vault (wrapped), outbox, schedule definitions, governed pages (`o-pages` and `t:` pages in PostgreSQL per [ADR-0020](../adr/0020-memory-layer.md)), snapshot manifests and head pointers, deletion log, memory journal | continuous WAL archive + base backup (`backup.schedule`, default daily) | any time within retention (PITR) | `backup.retention` |
| Hub database, schema `oban` | queued, scheduled, executing and retryable jobs | same database, same WAL | **the same** point as `hub` | `backup.retention` |
| Hindsight database | banks `u:`, `ta:`, `t:`, `o:`; documents, memories, observations, embeddings | its own database. If `hindsight.database.sameClusterAsHub=true`, the same WAL stream and base backup as the hub database; otherwise its own WAL archive and base backup | same cluster: the hub point. Separate cluster: its own backup point brought forward by the memory journal (13.6.3) | `backup.retention` |
| Bundled Keycloak database (option) | realm, users, groups, clients | same bundled cluster, own database | the hub point | `backup.retention` |
| Object store | snapshot archives and manifest copies, artifacts, logs, uploads, skill bundles, the knowledge Git store | bucket **versioning** (required in pilot and production, preflight `PF-S3-02`); non-current versions expire after `backup.retention` | any time within retention, by version listing | `backup.retention` for non-current versions |
| Git repository of governed pages | the export of `o-pages` (and team pages where the team enabled export), one commit per published version | daily `git bundle create --all` to `backup.target/git/`, plus the live repository in the versioned bucket | last bundle; the hub database is the source of truth and can re-export | `backup.retention` |
| Replay journal | deletion log, revocation log and memory journal segments (13.6.2) | append-only objects in `backup.target/journal/`, one segment per `backup.walArchiveTimeoutSeconds` or 1,000 entries | continuous | `backup.retention` + one base backup interval |
| Keys | KEK (in KMS or a `Secret`), not in any backup | key escrow per 13.6.5 | n/a | as long as any backup within retention uses the KEK |
| Configuration | Helm values (without secret values), chart version, image digests | stored by the release as a `ConfigMap` and copied to `backup.target/config/` at each upgrade | per release | `backup.retention` |

Not backed up: agent pods (no persistent volume in v1; their state is the snapshot in the object
store), gateway state (none), model endpoint caches, metrics and traces (company observability
retention applies).

### 13.6.2 Hub and Oban in one database

The hub and Oban share one database with two schemas. This is binding: an install with a separate
Oban database is not possible: the values file has no key for a separate queue database, and
preflight `PF-DB-03` verifies that the hub role owns both schemas `hub` and `oban` in the database
named by `database.url`. Consequences:

- Gleam uses Ecto SQL/Postgrex as its sole hub DB bridge. Parameterized domain SQL and
  `Oban.insert` execute in the same process inside one `Repo.transaction`. Abort on either error;
  approval and resume job restore together. No second queue, async handoff or separate connection;
- a thin Elixir `Oban.Worker` calls Gleam with `Dynamic` arguments. Decode to a typed `Result`
  before effects. Quarantine invalid input; bound transient retries by attempts and deadline.
  After recovery recheck the domain operation key, current epoch, grant and checkpoint version:
  a redelivered job cannot by itself authorize a send;
- the outbox (messages to Mattermost, tool calls with an operation key) is a table in `hub` and is
  restored to the same point as the jobs that deliver it;
- one PITR target (time or LSN) defines the whole hub state.

### 13.6.3 Hindsight: consistent restore point or reproducible source

Hindsight's database is separate because Hindsight is adopted unmodified and manages its own
schema. Its consistency with the hub is defined in one of two ways, chosen by
`hindsight.database.sameClusterAsHub`:

1. **Same cluster (default).** Both databases are in one PostgreSQL cluster. A PITR of the cluster
   to target `T` gives a hub and a Hindsight state that existed together at `T`, because both are
   in one WAL stream. This is the consistent restore point.
2. **Separate clusters.** The hub keeps a **memory journal** in the `hub` schema: one row per
   memory write the hub accepted (`retain`, `publish`, `promote`, `forget`, `erase`), with a
   monotonically increasing `journal_seq`, the bank, the `Idempotency-Key`, the operation, the
   principal and, for writes, the content as sent to Hindsight. Every Hindsight backup records the
   highest `journal_seq` it contains (the hub writes a watermark row into a Kumoren table in the
   Hindsight database through the validator extension after each acknowledged write). Restoring
   Hindsight to its backup and replaying journal entries with `journal_seq` greater than the
   watermark, in order, by `Idempotency-Key`, reproduces the state at the hub's restore point.
   Hindsight's derived observations are recomputed by Hindsight from the replayed writes; they
   are not expected to be byte-identical, only complete and free of forgotten items.

The memory journal is kept for `backup.retention` plus one base backup interval of Hindsight.
Forget and erase entries hold ids only. When an item is forgotten, the content field of its earlier
journal entries is cleared in the same transaction, so the journal never keeps content that the
user removed. A restore older than the journal's oldest entry cannot be brought forward. The restore
runner refuses it with `hindsight_journal_gap` and offers only the same-cluster method or an
explicit "restore memory older than the hub" choice. A platform admin must confirm that choice, and
the drill report records it.

### 13.6.4 Object versions and Git of governed pages

- Snapshot archives are written at immutable keys with the generation and SHA-256 in the key
  ([06-hermes-lifecycle.md](06-hermes-lifecycle.md#66-snapshots-two-archives-one-manifest-generations-closes-b08)),
  with version IDs and digests recorded for recovery. The isolated hub restore process uses
  `ListBucketVersions` (paginated `ListObjectVersions`) and `GetObjectVersion` on the approved
  source only. Match the signed manifest, tenant, generation, key, version and both digests,
  never the latest object by default. A missing version, failed signature or mismatch stops
  recovery for any required object. Resolve replayed erasures first: a tombstoned version must
  remain absent, not be fetched to satisfy an obsolete manifest. Stage verified bytes inside
  the trusted hub, never in an agent pod.
- Before wake the hub filters both archives against current source ACLs after deletion and
  revocation replay. Exclude denied sessions and derivatives, audit exclusions without content,
  and withhold anything whose provenance or permission is uncertain. If safe separation cannot
  be proved, refuse the view. Sign the filtered digests, original manifest digest and generation,
  exclusion commitment, principal, agent, wake and ACL revision together. Check eligibility again
  at each delivery, retry and range before sending bytes. Reject stale views and recompute after
  a change. Pods verify the signed binding and bytes before startup; originals never cross this
  boundary, even on a fully allowed restore. A prior handle cannot fetch excluded data.
- On user or agent erasure fence writes and deny reads first. The isolated hub purge process
  enumerates every version and delete marker of each approved key (`ListBucketVersions`),
  deletes by explicit ID (`DeleteObjectVersion`) and relists all pages until absence is proved.
  Check per-ID failures, including retention locks. On error keep access blocked, audit the
  failed role/action, retry within bounds and escalate; never report a partial purge as complete.
  Replay deletion records before reopening a restored destination. Never purge the backup or
  journal under that role. A drill exercises erasure on its isolated copy only.
- The governed pages repository is an export: the hub database is the source of truth for page
  versions, approvals and ACLs. After a restore, `kumoren knowledge reexport --since <T>` rebuilds
  commits after the restore point from the database. The Git bundle is the second copy for the case
  where the bucket is lost, and the source for audits that need history in Git form.
- Objects written after the hub restore point (archives of newer generations) are orphans. The
  restore runner lists them; a garbage collection job deletes them after `backup.retention`, so a
  wrong restore can still be corrected.

### 13.6.5 Access to decryption keys

Backups contain wrapped data keys only. A restore is useless without the KEK. Therefore:

1. **KMS provider.** The restore identity (the service account of the restore runner in the target
   or drill namespace) needs the `unwrap` permission on every KEK id referenced by backups within
   retention. This permission is separate from the hub's normal `wrap`/`unwrap` permission and is
   granted by the company's key administrator, not by the Kumoren operator. The cluster-admin step
   documents the request ([12-installation.md](12-installation.md#124-cluster-admin-step-once-before-the-install)).
   Without it the drill fails with `kms_unwrap_denied`.
2. **Secret provider.** The KEK `Secret` is not in the cluster backup that Kumoren takes. The
   operator exports it at install with `kumoren keys escrow` into an encrypted file (age or
   OpenPGP recipient chosen by the company) and stores it outside the cluster. The admin screen
   shows the date of the last escrow and the KEK ids it covers. The installer warns at every
   upgrade when a KEK id has no escrow record.
3. **Retention of old KEKs.** A KEK may be disabled in the KMS after rewrap, but it must not be
   scheduled for destruction until the oldest backup that references it has expired. `kumoren
   keys status` lists, per KEK id, the newest backup that still contains rows wrapped with it.
4. **Other secrets.** Database passwords, object store keys, OIDC client secrets and model provider
   keys are not in backups. The restore checklist (13.8) requires them from the company's secret
   store. Tokens in the vault (tool refresh tokens, Mattermost bot token, turn signing keys) are
   restored with the database and unwrapped through the KEK.
5. **Verification.** The drill unwraps one data key per KEK id and verifies a turn token signed with
   the restored signing key (13.9.2).

## 13.7 Retention

`backup.retention` is a required setting with no default (owner decision 5). It accepts a duration
(`30d`, `12w`) and applies to:

- WAL and base backups of the hub and Hindsight databases (the oldest base backup kept is the newest
  one older than the retention window, so PITR covers the whole window);
- non-current object versions in the bucket (the storage owner sets the lifecycle rule; the
  chart does not modify it, and the admin screen flags a missing rule);
- Git bundles;
- replay journal segments (plus one base backup interval);
- the deletion log and the revocation log, which are kept at least as long as the oldest backup,
  because a restore of that backup must replay them.

Rules:

1. Retention is a setting, not a promise. The documentation and the admin screen say "kept for the
   configured `backup.retention`", never a number of days.
2. A shorter retention takes effect for new expiry decisions only after one full retention window
   of the old value has passed for backups that already exist, unless the operator confirms
   `--apply-now`, which is audited. This prevents an accidental change from deleting the restore
   points of the current incident.
3. Erasure requests do not edit backups. Backups expire with retention, and the deletion log
   removes erased data from any restore before traffic
   ([08-memory-and-knowledge.md](08-memory-and-knowledge.md)). The company's privacy notice must
   state the configured retention.
4. `audit.retention` and `snapshot.keep_*` are separate settings with their own meaning
   ([12-installation.md](12-installation.md#125-helm-values-reference)).

## 13.8 Restore

### 13.8.1 Inputs

A restore needs: a target time `T` (or a named restore point), the backup location, the Helm values
and chart version recorded for the release that was running at `T` (13.6.1), the secrets of 13.6.5
item 4, the KEK access of 13.6.5, the scoped identities of 11.8 and a target namespace. The restore always starts in an isolated
mode, even for a real recovery. The drill (13.9) and a real restore use one runner,
`kumoren restore`, with the same steps; a drill only differs in its namespace and teardown.

### 13.8.2 Steps

1. **Isolate.** Install the release in the target namespace with `isolation=true`: ingress
   disabled, a NetworkPolicy that allows egress only to the backup target, approved object sources, the KMS, the IdP
   endpoints used by `IdpStatus`, and in-namespace services; Oban started with all queues paused and
   the schedule producer disabled; all outbound adapters in `record` mode.
2. **Restore the hub database** to `T` (PITR) from `backup.target` via the independent hub
   restore process. Keep all object reads closed to users until step 8 passes.
3. **Restore Hindsight** to `T` (same cluster) or to its newest backup before `T`, then replay the
   memory journal up to the hub's last `journal_seq` (separate clusters).
4. **Restore keys.** Verify KEK access; load the signing keys from the vault.
5. **Replay the journal after `T`.** From the replay journal segments in the backup target, apply,
   in order: the **deletion log** (forget purges, erasures, user and agent deletions, object
   purges, page deletions) and the **revocation log** (principal revocations, grant revocations,
   tool connection revocations, Mattermost unlinks, role and group mapping changes that remove
   rights). Entries are idempotent by their id. Additions after `T` are **not** replayed: they are
   lost, and the report lists their count and time range. Stage only surviving version-pinned
   objects in isolated destination storage (13.6.4). Keep the restored system closed on a gap
   in the replay log or an unverified erasure.
6. **Re-check identity.** Run the background start check for every principal with an active offline
   grant or a scheduled job: `IdpStatus` status and groups. Principals that are `disabled` or
   `not_found` are revoked with the sequence of 5.7.1 before any job can run.
7. **Reconcile the outbox without sending.** Fence pre-restore leaders. A restored row is not
   evidence of non-delivery: consumption and dispatch may have occurred after `T`. Invalidate
   potentially spent `once` decisions, even if the snapshot says unused. Preserve the logical
   key and immutable request binding. Mark uncertain outcomes `unknown`; resolve against trusted
   receipts or permitted read-only probes after isolation. An existing Mattermost post can prove
   delivery; an absent search hit does not guarantee non-delivery. Hold unresolved cases for
   review (`needs_review` in the outbox); never replay an unsafe unknown operation.

   After reopening, only chapter 4 reconciliation can permit a bounded retry (including keyed
   and natural operations). A consumed `once` requires fresh approval even after proven pre-send
   failover. Revalidate a live session or managed grant on every attempt. Require fresh
   `mutations:authorize` with current epoch, rights, unchanged binding and budget before dispatch;
   refuse changed arguments, expired guarantees or revoked access. A key is not permission.
8. **Verify** (13.9.2): reads, queues, keys, snapshots, no real sends.
9. **Open traffic.** For a real restore: the operator confirms the verification report; the runner
   resumes Oban queues in the order `revocation`, `default`, `background`, `compute`, turns outbound
   adapters to `live`, enables ingress and the schedule producer, and switches DNS or the ingress host.
   Missed schedules in the gap are not fired in bulk: each schedule runs at most once, at its next
   regular time (a setting `scheduler.catchUp=false` by default).

During steps 1–8 permit only IdP and KMS checks, scoped reads of backup and object sources,
restoration into isolated storage and the drill report write under `backup.target/drills/`.
No external business traffic, source mutation or live purge is permitted.

## 13.9 Isolated restore drill

### 13.9.1 Schedule and scope

The drill runs automatically on `backup.drill.schedule` (default monthly), before every major
release, after a PostgreSQL major upgrade and after a change of `backup.target`. A platform admin can
start it on screen 20 (`POST /api/v1/admin/restore-drills`,
[12-installation.md](12-installation.md#1212-screen-20-install-and-settings)) or with
`kumoren restore --drill`. The drill restores the newest backup to a target `T` = start time minus
`backup.rpoTarget` / 2 (so it exercises PITR, not only the latest base backup) into
`backup.drill.namespace`. It runs steps 1–8 of 13.8.2 and then tears the namespace down. It never
runs step 9.

The drill namespace has a `ResourceQuota` sized from the minimal stand, created by the cluster-admin
step; the drill runs one hub replica, Hindsight, and a database restored from backup. It starts no
agent pods. Snapshot archives are read only for verification.

### 13.9.2 Verification

| Check | Pass condition |
|---|---|
| `DR-DB-01` hub restore | PITR completed to `T`; schemas `hub` and `oban` at the migration version recorded at `T` |
| `DR-DB-02` heartbeat | the latest `backup_heartbeat` row (written every 60 s by the leader) is not older than `backup.rpoTarget` before `T`; its age is the measured RPO |
| `DR-HS-01` Hindsight point | same cluster: Hindsight restored to `T`; separate: journal replayed without gap; watermark equals the hub's last `journal_seq` |
| `DR-JR-01` deletion replay | every deletion log entry after `T` applied; a sample of 20 forgotten items (or all if fewer) is absent from recall, search, the knowledge API and all versions and markers of the isolated object keys |
| `DR-JR-02` revocation replay | every revocation log entry after `T` applied; for a sample of revoked principals: no active grants, no queued background runs, open checkpoints cancelled |
| `DR-ID-01` identity re-check | every principal with an offline grant or a schedule has a status check result; `disabled`/`not_found` principals revoked |
| `DR-KEY-01` KEK access | one data key unwrapped per KEK id referenced by the restored database |
| `DR-KEY-02` signing key | a turn token signed with the restored signing key verifies against the restored JWKS |
| `DR-RD-01` reads | a fixed list of read-only API calls returns `200` with consistent data: agents list, a conversation of a sample agent, approval history, audit range around `T`, registry entries, governed page versions, memory recall for a sample `u:` bank with the drill's service principal under break-glass rules that are audited |
| `DR-RD-02` snapshots | for 20 sample non-erased agents, the head manifest exists in the object store and both archive digests match; recover a deliberately overwritten fixture by old version ID; verify signed mixed-ACL views in the hub without starting pods |
| `DR-RD-03` Git | the newest Git bundle verifies (`git bundle verify`) and its head commit matches the governed pages version at `T` or earlier |
| `DR-Q-01` queues | Oban schemas readable; job counts by state and queue reported; no job executed (all queues paused); hub schedule definitions present |
| `DR-Q-02` outbox | outbox reconciled: counts of `pending` and `needs_review` reported; no uncertain send runnable and no spent approval reactivated |
| `DR-OUT-01` no real sends | egress proxy and NetworkPolicy counters show zero connections to Mattermost, MCP upstreams, model endpoints and any host outside the allow list; the `record` table lists what would have been sent |
| `DR-RTO-01` time | the time from drill start to the end of `DR-RD-01` is the measured RTO |

A failed check fails the drill. The report (`GET /api/v1/admin/restore-drills/{drill_id}/report`) is
JSON plus a printable HTML rendering, stored in `backup.target/drills/`. It lists each check, its
evidence, the measured RPO and RTO against targets, the lost window of additions after `T`, and the
`needs_review` outbox entries. Screen 20 shows the last drill result, the measured values and the
date of the last successful drill. An alert fires when no drill has passed within twice
`backup.drill.schedule`.

### 13.9.3 Drill states

| State | Meaning | Next |
|---|---|---|
| `queued` | accepted, waiting for the drill namespace to be free | `provisioning` |
| `provisioning` | release installed in isolated mode | `restoring` or `failed` |
| `restoring` | databases restored, Hindsight brought to the point | `replaying` or `failed` |
| `replaying` | journal replay and identity re-check | `verifying` or `failed` |
| `verifying` | checks of 13.9.2 | `passed` or `failed` |
| `passed` / `failed` | report written | `torn_down` |
| `torn_down` | namespace objects deleted, restored volumes released | final |

Only one drill runs at a time. A second request returns `409 conflict` with the running `drill_id`.

## 13.10 RPO and RTO

### 13.10.1 Definitions

- **RPO** is the largest window of committed changes that a restore to the newest possible point
  can lose. It is measured as `T_incident − T_restored`, where `T_restored` is the time of the
  newest `backup_heartbeat` row present after restore and `T_incident` is the time the primary
  stopped (in a drill: the requested target `T`).
- **RTO** is the time from the decision to restore to the moment the verification of 13.9.2 has
  passed and traffic can be opened. It excludes the time to decide and the time to obtain missing
  company secrets; the report states both separately if they occurred.

### 13.10.2 Targets and what drives them

| Part | Default target | Driven by |
|---|---|---|
| Hub and Oban | RPO ≤ `backup.rpoTarget` (15 min) | `backup.walArchiveTimeoutSeconds` (300 s) plus upload time; HA stand with synchronous standby: RPO 0 for a primary failure that does not destroy the standby |
| Hindsight | same as hub (same cluster) or hub RPO + journal replay (separate) | as above |
| Deletions and revocations | RPO 0 for their effect: they are replayed from the journal even if their database rows are lost, as long as the segment reached `backup.target` (≤ 1 segment interval) | journal segment interval |
| Object store | RPO 0 for overwrite and deletion by mistake (versioning); bucket loss depends on the company's store replication | company store |
| Governed pages Git | 24 h for the bundle; 0 effective, because it is re-exported from the database | `backup.schedule` |
| Whole installation | RTO ≤ `backup.rtoTarget` (4 h) | database size and restore throughput; WAL replay length since the last base backup |

The targets are settings; the drill measures the real values. If a measured value exceeds its
target in two consecutive drills, the admin screen shows a red status, and capacity planning
([14-performance-and-quality.md](14-performance-and-quality.md)) must add base backups or restore
throughput. A company that needs a smaller RPO uses a synchronous standby (HA stand) and lowers
`backup.walArchiveTimeoutSeconds`.

## 13.11 Incident runbooks

Each runbook starts from a symptom the operator sees, names the signal that detects it, and gives
the action. Alerts are defined in [14-performance-and-quality.md](14-performance-and-quality.md);
error codes are those of [04-planes-and-contracts.md](04-planes-and-contracts.md) and the install
catalogue of [12-installation.md](12-installation.md#1211-install-error-catalogue).

| Symptom | Detection | Action |
|---|---|---|
| Users cannot log in | login error rate; `oidc_*` errors; preflight `PF-IDP-*` on demand | run `kumoren preflight --only idp`; check issuer, CA and client secret; if the bundled Keycloak is used, check its pod and database; do not disable OIDC checks |
| `IdpStatus` errors, background work deferred | `background.deferred` count; adapter error rate | background starts defer up to `background.idpDeferMax`, then fail; check the adapter credential and IdP reachability; never switch to "allow on error" |
| Hub leader flapping | leader changes per hour; epoch increments | check direct database connectivity (`database.directUrl`), pooler mode, network; mutations are safe due to epoch checks; scale down to one replica if needed while investigating |
| Database primary lost | readiness red; CloudNativePG failover event or external DB alert | HA: automatic failover, verify the hub reconnects and the leader re-acquires; minimal stand: restore (13.8) |
| Database disk full | disk usage alert; write errors | extend the volume; check WAL archiving (a failing archive keeps WAL locally); fix `backup.target` access |
| WAL archiving stopped | WAL age alert > `backup.walArchiveTimeoutSeconds` × 2; `PO-BAK-01` | fix backup target credentials or network; RPO is growing; record the gap in the incident log |
| Oban queue grows, jobs not running | queue depth and job age alerts | check paused queues (after a drill or restore), leader health, executor errors; do not delete jobs; resume queues in the order of 13.8.2 |
| Agent pods do not wake | wake failure rate; pods stuck in `waking` | run postflight `PO-STOR-01` and `PO-RTC-01`, and preflight `PF-K8S-04`; check node pool, RuntimeClass and quota (`storage_class_unusable`, `quota_insufficient`) |
| Snapshot save failures | `save_failed` count; object store errors | check object store credentials and capacity; affected agents stay awake until saved or show unsaved state ([06-hermes-lifecycle.md](06-hermes-lifecycle.md#664-unsaved-state)) |
| Hindsight down | recall timeouts; `memory_unavailable` | turns continue without recall; retain queued; restart or restore Hindsight; same-cluster restore or journal replay |
| Model endpoint failing | gateway error rate per endpoint | no silent fallback; users see the error and may pick another allowed model; operator disables or fixes the endpoint |
| Duplicate outbound messages | Mattermost duplicate reports; outbox operation key collisions | stop the channel adapter (`record` mode); compare outbox and channel by operation key; resume when the cause is fixed |
| Suspected credential leak | security report; unusual audit pattern | rotate per 13.5 first; filter audit by key id; revoke affected grants and principals |
| Signing key compromised | operator decision | `kumoren keys rotate turn-signing --revoke-old`; turns re-fetch tokens |
| Restore drill failed | drill status `failed`; alert | read the failing check; fix key access, backup target or journal gap; rerun; do not shorten retention until a drill passes |
| Upgrade stuck in migrate phase | data migration job discarded | read batch error; fix and resume, or roll back (13.4) |
| Accidental deletion by an admin | user report; audit | restore the object version or the page version; for database rows, restore to a drill namespace and copy the rows through the admin API; never restore the production database for a single deletion |
| Cluster lost | everything down | new cluster: cluster-admin step, install with the recorded values, restore (13.8) from `backup.target`; target RTO applies |

Each incident is recorded in the audit stream with start, end, actions and the runbook used.

## 13.12 Acceptance

1. `oban` is a schema of the hub database; the chart offers no separate queue database and
   `PF-DB-03` verifies both schemas.
2. A PITR of the hub database restores `hub` and `oban` to one point; a job and its state change
   are never restored separately.
3. With `sameClusterAsHub=true`, a drill restores Hindsight to the same point; with `false`, the
   drill replays the memory journal and `DR-HS-01` passes without a gap.
4. The backup covers the hub database, Hindsight, the versioned bucket, Git bundles, the replay
   journal and configuration; the drill checks each.
5. An install without `backup.retention` is refused; no document or screen states a number of days.
6. A drill fails with `kms_unwrap_denied` when the restore identity lacks unwrap permission, and
   passes after the key administrator grants it.
7. A forget and a principal revocation made after the restore point are applied before any read
   check passes in a drill.
8. During a drill the egress counters to Mattermost, MCP upstreams and model endpoints are zero, and
   the `record` table lists the messages that would have been sent.
9. Each drill reports measured RPO and RTO; screen 20 shows them next to the targets.
10. Upgrade from `R−1` repeats every preflight and postflight check; rollback to `R−1` works without
    a restore while no contract migration of `R` is applied.
11. Every rotation in 13.5 completes without downtime of the hub, and old material is removed only
    after the new material is verified.
12. Each runbook row is exercised at least once before v1 in a game day on the HA stand.

## 13.13 Decision records

- [ADR-0029: Backup and restore topology](../adr/0029-backup-and-restore-topology.md) — **new**,
  closes review B09.
- [ADR-0032: Install checks split, OIDC default](../adr/0032-install-checks-split-oidc-default.md) —
  checks repeated on upgrade and rollback.
- [ADR-0026: Hub leadership, sessions and epoch-checked mutations](../adr/0026-hub-leadership-sessions-epoch.md) —
  leadership during rolling upgrades.
- [ADR-0028: Workspace snapshots — two archives, one manifest, generations](../adr/0028-workspace-snapshots-two-archives.md) —
  immutable archive keys used by restore.
- [ADR-0022: Background start check and revocation](../adr/0022-background-start-check-and-revocation.md) —
  identity re-check after restore.
- [ADR-0020: Memory as a separate layer](../adr/0020-memory-layer.md) — Hindsight and governed pages.
- [ADR-0004: All platform state in one PostgreSQL](../adr/0004-state-in-postgres.md) — one transactional store.
- [ADR-0011: Install: Helm chart and in-hub reconcile, no CRD operator](../adr/0011-install-helm-without-operator.md) —
  upgrade and rollback are Helm releases.
