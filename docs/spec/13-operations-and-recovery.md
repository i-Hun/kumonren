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
| Protected deny authority | independent service supplied by company security (§13.6.6), outside Helm and backup administration; adapter and probes: own, no reference |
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
2. **One cluster, separate databases.** Hindsight owns its schema; the hub owns provenance and
   authorization. One WAL stream fixes the recovery point, not cross-database atomicity. Splitting
   clusters is disabled without the additional proof in 13.6.3.
3. **A backup is the whole topology, not one database and one bucket.** It contains the hub
   database, the Hindsight database, the object store with object versions, the Git repository of
   governed pages, the independent deny journal and head, and a documented path to the decryption keys (13.6).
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
   Evaluate the **rollback barrier (§13.4.1)** before rendering hooks or selecting Helm flags.
2. **Pre-upgrade backup.** The `pre-upgrade` hook asks for a fresh base backup of the hub database
   and of the Hindsight database, waits until the WAL position of the backup is archived, writes a
   Git bundle of the governed pages repository, and records a **restore point** named
   `pre-upgrade-<R>` with the WAL position, the Hindsight backup ID, the protected deny head and
   object store time plus a verified same-cut Keycloak backup if bundled. The upgrade stops with `pre_upgrade_backup_failed` when any part fails.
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
   using. This postpones only the hub schema barrier; apply §13.4.1 to the entire release.

Hindsight upgrades follow the same order with one difference: Hindsight migrations are not
guaranteed to be expand-only, so the hub pauses memory writes (retain, publish, forget purge)
during the Hindsight migration job and queues them in Oban by `Idempotency-Key`. Permit old
reads only with proven compatibility; otherwise close recall before migration. When permitted
by the release barrier, turns continue without recall
(`memory.recall_skipped`, [08-memory-and-knowledge.md](08-memory-and-knowledge.md#814-failure-modes)).

### 13.3.3 What users see

- In HA, turns may reconnect through the internal turn API only after admission reopens.
  Recheck live authority under [§5](05-identity-and-security.md); a heartbeat is not a grant.
  Do not resume stopped or revoked work. Reconcile uncertain attempts before retry (§13.8).
- Show admins the upgrade banner and affected users maintenance during single-replica downtime.
  Keep gated features hidden until step 8.
- Pause dispatch while fenced or in maintenance. Every new background start, including retries
  and continuations, passes the [§5.6 check](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check).
- Agent pods are not restarted by a hub upgrade. The runtime image changes only through runtime
  rollout.

### 13.3.4 Upgrade failure modes

| Failure | Detection | Behaviour |
|---|---|---|
| Preflight fails | install error code from [12-installation.md](12-installation.md#1211-install-error-catalogue) | nothing changes; the release stays on `R−1` |
| Expand migration exceeds `upgrade.maxLockMs` | migration job lock timeout | the migration is rolled back in its transaction; the upgrade stops with `migration_lock_timeout`; old pods keep serving |
| New hub pod fails postflight | gate red for the new digest | the candidate may be Ready but never admits traffic; only a compatible plan may use Helm `--atomic`; otherwise stay closed and use §13.4.2 |
| Data migration batch fails repeatedly | Oban job discarded after `max_attempts` | feature flags stay off; the admin screen shows the batch and error; the operator fixes and resumes, or rolls back (13.4) |
| Hindsight migration fails | job exit code | keep memory closed and writes queued; reverse a compatible migration or use the coordinated restore of 13.4.2; never roll back one database alone |

### 13.3.5 PostgreSQL major upgrade

A PostgreSQL major upgrade is not part of a Kumoren release. For the bundled cluster, the operator
uses the CloudNativePG procedure (new cluster from a backup or an import, then switch
`database.url`). For an external database, the company's DBA owns it. In both cases: fence writers
on the old cluster and wait for a confirmed barrier, or stop all writers, before the copy; take a
restore point first, run preflight against the new server (`PF-DB-*` checks verify version,
extensions and roles), switch the URLs with a Helm upgrade, run postflight, then run a restore
drill from a backup taken on the new server before deleting the old one. After the switch the old
cluster stays fenced and read-only; any write to it fails closed.

## 13.4 Rollback

### 13.4.1 Application rollback

**One release-wide barrier.** Before every upgrade step and any automatic or manual rollback,
record compatibility of both binaries with hub/Oban schemas, pending jobs, Hindsight,
Keycloak, snapshot formats, deny history and replay fences. Permit `kumoren rollback`,
`helm rollback` and `--atomic` only for a proven backward-compatible plan with no applied
contract change. Otherwise reject automatic rollback **before** migration, require a verified
coordinated restore point, drain and fence old readers, writers and senders, and persist the
barrier outside the release. No old binary may resume on failure: fix forward under maintenance
or use §13.4.2. Test a failed postflight after each irreversible migration, including direct
Helm: no old reader, traffic or dispatch. In the compatible case:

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
`pre-upgrade-<R>` restore point under 13.8. Replay restrictions, not post-point additions
(including memory, approvals and conversations). Report the loss interval and quarantine possible
effects. A release unable to enforce the current deny format or replay barrier cannot serve;
recover with a compatible runner. This is why contract migrations wait for the next release.

### 13.4.3 Runtime and component rollback

- **Agent runtime image:** rollback is a runtime rollout to the previous pin
  ([06-hermes-lifecycle.md](06-hermes-lifecycle.md#683-progress-and-rollback)). Apply 6.8.4 to a
  newer Kumoren Engine home format. Rebuild disposable SQLite `state.db` locally, render trusted
  `config.yaml` read-only at `KUMOREN_HOME=/home/agent/.kumoren` and resume from hub checkpoints,
  never from a restored cache or a different engine.
- **Gateways and the egress proxy:** Helm rollback of their digests; no state.
- **Bundled Keycloak:** no database downgrade or independent rewind. Apply §13.4.2 and
  §13.8.2 step 6. Disable a principal after backup: even a valid restored token cannot open
  access without independent current evidence.

## 13.5 Secret and key rotation

Every secret has an owner, a rotation trigger and a procedure that does not stop the service. All
rotations are audited (`key.rotated`, `secret.rotated`) and shown on the admin screen with the date
of the last rotation. `kumoren keys rotate <name>` drives the rotations that the hub controls;
external credentials are rotated in the company's systems and then re-applied by a Helm upgrade or
the external secret operator the company uses.

| Secret | Where it lives | Trigger | Procedure | Effect on users |
|---|---|---|---|---|
| Key encryption key (KEK) | company KMS (`vault.kekProvider=kms`) or a Kubernetes `Secret` (`secret`) | yearly, or suspected compromise | add a new KEK id; new rows use it; the Oban job `VaultRewrap` rewraps data keys in batches; after zero rows retain the old KEK for unwrap only until §13.6.5 permits destruction ([05-identity-and-security.md](05-identity-and-security.md#5112-envelope-encryption)) | none. **The old KEK must stay usable for restore as long as any backup within `backup.retention` contains rows wrapped with it** (13.6.5) |
| Turn token signing key (ES256) | vault | every 30 days; immediately on compromise | publish the new key in JWKS next to the old one; sign with the new key; drop the old key after the longest §5 turn token lifetime. On compromise do not overlap; journal revocation first (§13.6.6): `kumoren keys rotate turn-signing --revoke-old` | normal: none. Compromise: running turns get `token_expired` and re-fetch a token |
| Database passwords | Kubernetes `Secret` (`database.passwordSecret`) | per company policy | create a second role password (PostgreSQL supports one password per role, so rotation uses two login roles, `kumoren_a` and `kumoren_b`, members only of the non-owner runtime group (§11.7)); switch the `Secret`; rolling restart of the hub; drop the old password | none (rolling) |
| Object store identities | separate `objectStore` Secret references (11.8, 12.5) | per company policy or exposure | rotate one identity at a time; repeat policy checks and scoped probes, verify the replacement in its workload before retiring the old key | none; never substitute the serving identity for restore or purge |
| Backup target keys | `objectStore.backupSecret` in the isolated hub writer only | per company policy | rotate as above; `kumoren backup check` verifies new WAL via independent restore read-back; database pods use mTLS, not storage keys | none; a gap in archiving is detected by `PO-BAK-01` and the WAL age alert |
| OIDC client secret | Kubernetes `Secret` (`idp.clientSecretRef`) | per company policy | the IdP allows two client secrets during rotation where supported; otherwise update during a short window; web logins in the window fail with `oidc_client_auth_failed` and retry | at most one failed login per user in the window |
| `IdpStatus` adapter credential | vault | per company policy | update through the admin screen; the hub runs the adapter's status call on a known active principal before saving | none; a failed save keeps the old credential |
| Model provider keys | model gateway `Secret` | per provider policy | update the `Secret`; the gateway reloads; the probe of API capabilities runs again ([10-models-and-compute.md](10-models-and-compute.md)) | requests in flight finish with the old key |
| Mattermost bot token, action secret | vault | per company policy; on leak | rotate in Mattermost; update in the vault; the adapter reloads within 1 minute | cards answered from Mattermost during reload fail and can be answered again |
| Gateway service tokens and mTLS certificates | Kubernetes `Secret`, issued by the chart's internal CA or the company CA | certificate lifetime minus 30 days | issue new certificates; both old and new CA trusted during overlap; restart gateways per §11.5; compromise bypasses overlap and fences old clients immediately | none |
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
| Hub database, schema `hub` | principals, teams, grants, registry, conversations, approvals, checkpoints, audit, vault (wrapped), outbox, schedule definitions, governed pages (`o-pages` and `t:` pages in PostgreSQL per [ADR-0020](../adr/0020-memory-layer.md)), snapshot manifests and head pointers, deny projection, optional split memory journal | continuous WAL archive + base backup (`backup.schedule`, default daily) | any time within retention (PITR) | `backup.retention` |
| Hub database, schema `oban` | queued, scheduled, executing and retryable jobs | same database, same WAL | **the same** point as `hub` | `backup.retention` |
| Hindsight database | banks `u:`, `ta:`, `t:`, `o:`; documents, memories, observations, embeddings | own database in the hub cluster, same base backup and WAL | hub point; split requires 13.6.3 | `backup.retention` |
| Bundled Keycloak database (option) | realm, users, groups, clients | same bundled cluster, own database | the hub point | `backup.retention` |
| Object store | snapshot archives and manifest copies, artifacts, logs, uploads, skill bundles, the knowledge Git store | bucket **versioning** (required in pilot and production, preflight `PF-S3-02`); non-current versions expire after `backup.retention` | any time within retention, by version listing | `backup.retention` for non-current versions |
| Git repository of governed pages | the export of `o-pages` (and team pages where the team enabled export), one commit per published version | daily `git bundle create --all` to `backup.target/git/`, plus the live repository in the versioned bucket | last bundle; the hub database is the source of truth and can re-export | `backup.retention` |
| Deny journal and protected head | logical deletions and authority reductions (13.6.6) | independent synchronous commit before success; immutable segments in `backup.target/journal/` are archive copies only | latest verified head, **not** PITR | through last dependent restore point |
| Memory replay journal (split only) | accepted memory changes through the hub point | hub WAL plus protected segments | 13.6.3 | `backup.retention` plus one base backup interval |
| Keys | KEK (in KMS or a `Secret`), not in any backup | key escrow per 13.6.5 | n/a | as long as any backup within retention uses the KEK |
| Configuration | Helm values (without secret values), chart version, image digests | stored by the release as a `ConfigMap` and copied to `backup.target/config/` at each upgrade | per release | `backup.retention` |

Not backed up: agent pods (no persistent volume in v1; their state is the snapshot in the object
store), gateway state (none), model endpoint caches, metrics and traces (company observability
retention applies).

### 13.6.2 Hub and Oban in one database

The hub and Oban share one database with two schemas. This is binding: an install with a separate
Oban database is not possible: the values file has no key for a separate queue database, and
preflight `PF-DB-03` verifies that the §11.7 non-login owner controls both schemas `hub` and `oban` in the database
named by `database.url`. Consequences:

- Use the §11.7 Elixir-owned `Ecto.Multi` for domain writes, outbox and `Oban.insert`;
  approval and resume job restore together. No second queue, async handoff or separate connection;
- a thin Elixir `Oban.Worker` calls Gleam with `Dynamic` arguments. Decode to a typed `Result`
  before effects. Quarantine invalid input; bound transient retries by attempts and deadline.
  After recovery recheck the domain operation key, current epoch, grant and checkpoint version:
  a redelivered job cannot by itself authorize a send;
- the outbox (messages to Mattermost, tool calls with an operation key) is a table in `hub` and is
  restored to the same point as the jobs that deliver it;
- one PITR target (time or LSN) defines the whole hub state.

### 13.6.3 Hindsight: consistent restore point or reproducible source

Start with `hindsight.database.sameClusterAsHub=true`. Restore the whole PostgreSQL cluster to
one target `T`. A transaction in one database does not commit a transaction in the other. Verify
against the hub's authorized ID/version and lineage inventory, including pending writes, failed
publications, invalidations and deletes. Hide orphans; do not promote a queued retain to saved.
Resolve missing acknowledged items or fail verification. Apply 13.6.6 before rebuilding indexes.
Never run inference, background consolidation or external callbacks to make a drill pass.

**Split admission contract (not a second launch profile).** Reject `false` at configuration
and restore unless the pinned adapter proves all of the following, including `DR-HS-01`:

1. Serialize accepted changes per installation in a transactional hub journal. Allocate the next
   `journal_seq` under the same locked counter as the commit, not a gap-prone SQL sequence.
   Cover retain, correction, invalidation, publication, promotion, undo, expiry, forget and erase,
   including scope deletes. Bind operation, stable key, bank, principal, source IDs, version,
   precondition and protected replay material for surviving writes. Clear prior live replay content
   on forget/erase; retain ID-only suppression records, not copies for replay. Protect old backups
   under 13.7. Pin exact applied results where regeneration would require model calls.
2. In the **same consistent provider snapshot** prove durable per-entry application by key and
   version, including delete receipts. A callback, successful enqueue or separate watermark write
   is not proof. Define `p` as the largest position for which **every** position from the verified
   base through `p` is accounted for. An ACK for `n+1` without `n` cannot advance past `n−1`.
   Require ordered application per dependent item; out-of-order independent writes beyond `p`
   need individual receipts. Otherwise quiesce and take a prefix-only snapshot or refuse it.
3. Bind backup identity, installation, timeline, prefix and receipt inventory to a hub barrier.
   Select a snapshot proved no newer than `T` (including every extra receipt); compare against
   the hub's committed cut `J(T)`, never wall clocks or LSNs from different clusters. Replay
   `(p, J(T)]` in order with original keys and version guards. Verify duplicates against receipts;
   never reinsert suppressed content. Count a suppressed write only with its covering denial.
   Reapply current denies, verify the exact surviving IDs, versions, provenance and deletion set
   including derivatives, and repeat replay to prove convergence. Missing base, gap, conflict,
   future data or unprovable coverage fails closed (`hindsight_journal_gap`); no stale-memory waiver.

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
- The hub database is authoritative for governed pages, approvals and ACLs. Verify an eligible
  bundle no newer than `T`; rebuild only surviving commits through `T` in isolation. Never import
  later pages, expose a raw historical repository or use Git to reverse a denial.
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
   shows the date of the last escrow and the KEK ids it covers. A missing or stale independent
   escrow record for any required KEK blocks upgrade and activation of a new KEK.
3. **Retention of old KEKs.** Stop new encryption on rotation but preserve restore unwrap
   until no live row, retained backup or recoverable WAL chain references the key. Unknown
   inventory blocks disable and destruction. Test two backups spanning rewrap: expire one,
   deny destruction and restore the other before retiring the final reference. `kumoren
   keys status` lists, per KEK id, the newest backup that still contains rows wrapped with it.
4. **Other secrets.** Database passwords, object store keys, OIDC client secrets and model provider
   keys are not in backups. The restore checklist (13.8) requires them from the company's secret
   store. Tokens in the vault (tool refresh tokens, Mattermost bot token, turn signing keys) are
   restored with the database and unwrapped through the KEK.
5. **Verification.** The drill unwraps one data key per KEK id and verifies a turn token signed with
   the restored signing key (13.9.2).

### 13.6.6 Deny journal and protected head

The **deny journal** is authoritative for restrictions across PITR. Place it outside the primary
cluster and its rollback, credential and failure domains. Require durable conditional append and
linearizable head reads. Keep a monotonic, rollback-protected head `(installation, generation,
sequence, digest)` under separate administration from archive writers and restore operators.
Authenticate the chain from a trusted genesis or sealed checkpoint. A signed but stale head, a
bucket listing, a local outbox and an intact archived prefix cannot prove the last ACK survived.
Provision and test these properties before admitting protected traffic; no asynchronous fallback.

Before bootstrap the security owner provisions an installation namespace on an independent
quorum-backed service, pins genesis and verifier roots out of band and supplies §12.5
references separately for reads, restriction writes and recovery. Implement over O6a:
`readHead` (authenticated fresh challenge), `readRange` (contiguous bodies by sequence),
`append(expectedHead,eventId,bodyDigest,body)` (stable receipt on exact replay; conflict on
changed body or stale parent), and a serialized admission barrier as below. Acknowledge only
after durable quorum commit. No serving, restore or archive identity may reset/truncate the
log or replace pins. PO-HEAD-01 races siblings, drops a commit reply, loses the primary site,
partitions a minority and replays a signed stale head: one successor, same receipt on retry,
no stale admission. Require provider failover evidence and a current binding, not just a URL.

- Include **key and certificate revocation** in the same journal: key id or serial, effective time,
  reason and signer. Replay it before publishing JWKS or unsealing; a token signed by a revoked key
  fails closed after restore. `DR-JR-03`: sign with a key revoked after the restore point and
  require rejection, not resurrection.
- Include **forget at tombstone time**, even inside undo, expiry, retirements, erasure, user,
  agent, page, context, source and object deletes, purges, principal/session/grant/connection
  revocations, unlinks and every narrowing of groups, roles, audiences or policy. Record stable
  non-reusable scope and version IDs, event ID, kind, effective time, deadline if any and previous
  digest, never content, credentials or raw requests. A scope denial covers descendants even if
  individual rows are missing. An upstream change not yet observed still requires live checks.
- Authenticate and serialize by affected scope. Fence new uses and drain or invalidate earlier
  local permits. Commit the immutable record **and** advance the protected head by expected-parent
  CAS as one durable publication (or persist the body first, then atomically publish its pointer).
  Rebase concurrent appends; a retry with the same ID and binding returns the original position,
  a changed binding fails. Apply the deny and invalidate dependent caches, handles and queued
  authority in the hub; commit its applied cursor with the changes. Only then ACK. Physical purge
  is tracked separately. No distributed transaction is assumed: if publication wins but local
  commit or ACK fails, the deny stands. Never compensate by deleting it.
- On timeout, partition or uncertain commit, do not ACK. Keep a durable pending fence until the
  same ID is resolved. Every serving instance must prove its applied prefix current against the
  protected head at admission, including on restart, failover and reuse; otherwise block affected
  reads, writes, probes and jobs (installation-wide if scope is uncertain). Serialize admission
  with revocation; this cannot recall an already accepted external claim (§4.14).
- Restore from a verified checkpoint of **active restrictions** and the complete chain through
  the independent current head, not a timestamp filter. Validate identity, continuity, signatures,
  digest and freshness. Reject rollback, fork, missing suffix, unknown head or unsupported event.
  Reapply idempotently by ID even when local cursor or rows disagree. Never replay later grants
  or undo as authority. Bind new authorized versions to new IDs; keep old generations denied.
  Compaction must preserve all effective scopes, deduplication and proof for every retained base.
  Neither retention override nor restore can reset the head.

Installation evidence must bind the installation ID, journal location, trusted head authority,
verification keys, writer and read-only recovery identities and failure domains. Exercise append,
read-back, denied overwrite and stale-head rejection on a disposable stream with the production
policy. Check this on install, upgrade and target or trust change. A successful archive write
alone is insufficient. To move the authority, fence writers, transfer the verified prefix,
bind the new generation to the old final digest and invalidate the old writer before reopening.

## 13.7 Retention

`backup.retention` is a required setting with no default (owner decision 5). It accepts a duration
(`30d`, `12w`) and applies to:

- WAL and base backups of the hub and Hindsight databases (the oldest base backup kept is the newest
  one older than the retention window, so PITR covers the whole window);
- non-current object versions in the bucket (the storage owner sets the lifecycle rule; the
  chart does not modify it, and the admin screen flags a missing rule);
- Git bundles;
- archived journal segments (plus one base backup interval); preserve the independent deny
  proof through the last dependent backup, clone or legal hold, and active restrictions beyond
  that under 13.6.6. Never expire a replay barrier while its source can be redelivered.

Rules:

1. Retention is a setting, not a promise. The documentation and the admin screen say "kept for the
   configured `backup.retention`", never a number of days.
2. A shorter retention takes effect for new expiry decisions only after one full retention window
   of the old value has passed for backups that already exist, unless the operator confirms
   `--apply-now`, which is audited. This prevents an accidental change from deleting the restore
   points of the current incident.
3. Erasure requests do not edit backups. Backups expire with retention; the deny journal
   suppresses erased data before traffic on every restore ([chapter 8](08-memory-and-knowledge.md)).
   The company's privacy notice must state the configured retention.
4. `audit.retention` and `snapshot.keep_*` are separate settings with their own meaning
   ([12-installation.md](12-installation.md#125-helm-values-reference)).

## 13.8 Restore

### 13.8.1 Inputs

A restore needs the independent journal, protected head and replay evidence (or explicit unknown
coverage), a target time `T` (or named restore point), backup location, Helm values
and chart version recorded for the release that was running at `T` (13.6.1), the secrets of 13.6.5
item 4, the KEK access of 13.6.5, the scoped identities of 11.8 and a target namespace. The restore always starts in an isolated
mode. Use one compatible runner, `kumoren restore`. A drill uses a read-only cut of independent
proofs and simulates fencing in its namespace; it never fences production or performs cutover.

### 13.8.2 Steps

1. **Isolate before boot.** Set `isolation=true`. Disable ingress, all Oban queues and producers, cron, wake, callbacks,
   Hindsight workers and live adapters (`record` only). Enforce default-deny egress with NetworkPolicy. For real recovery
   fence old senders, leaders, credentials, sessions and open connections outside the restored
   database. Establish a fresh installation incarnation that old tokens and workers cannot use;
   a restored epoch counter alone can repeat. Record the last possible old dispatch boundary.
   In-flight effects may still arrive; lack of a fence keeps dispatch closed.
2. **PITR** the hub and Oban to `T`. Pin source timeline, backup IDs and recovery incarnation.
3. **Stage Hindsight** at the same cut or the eligible base in 13.6.3. No memory delivery yet.
4. **Verify keys** including historical KEKs and journal trust roots. Do not reactivate revoked keys.
5. **Apply 13.6.6** through the protected head before any user read, memory replay or object
   staging. Suppress descendants, clear stale grants and invalidate pending work. Complete 13.6.3
   and stage only surviving pinned versions (13.6.4). Do not reconstruct additions after `T`.
   Report the loss window and proven counts; mark missing evidence unknown, never zero.
6. **Re-check identity.** Check current `IdpStatus` and groups for every offline grant and
   scheduled principal. Revoke disabled or missing principals per §5.7.1; defer unknowns. A
   rolled-back bundled IdP cannot attest its own freshness. Require independent confirmation or
   keep affected identities blocked. External source rights remain unverified until a live check.
7. **Install the replay barrier** (13.8.3) without sending. Reconstruct holds, age and stop rules.
8. **Verify** all checks in 13.9.2. Bind the report to the cut, incarnation, head and barrier state.
9. **Controlled opening (real restore only).** Under the admission fence, compare the current
   protected head and barrier with the verified report. On change repeat steps 5–8; on uncertainty
   stay closed. Require operator confirmation of the current report. Start with restricted ingress
   and independently authorized reconciliation only. Recheck current denials and both timers
   before enabling any producer. Resume eligible work in `revocation`, `default`, `background`,
   `compute` order, then scheduled work and live delivery behind the same barrier. Missed slots
   never fire automatically across the loss window, even with catch-up enabled. A new regular
   slot also needs proof it is distinct. Opening traffic does not release quarantined work.

During steps 1–8 permit only internal isolated restoration, scoped reads of backup, journal,
protected head, independent evidence and object sources, KMS and `IdpStatus` checks, isolated
storage writes and the report under `backup.target/drills/`. Use offline receipts or fixtures,
not live business probes. No live purge, model call, send, source mutation or production worker.
Perform real infrastructure fencing outside the isolated runner.

### 13.8.3 Replay barrier, including missing operations

Treat `(T, last possible old dispatch]` and all unsettled earlier attempts as uncertain. Widen
for clock error, late delivery and unknown endpoints; an unbounded window stays blocked. Example:
Oban has a job at `T`, its operation is created later, the recipient commits and the hub is lost.
Scanning restored operations finds nothing. **Default deny by source and scope**, not by known
outbox ID. Persist the barrier before admitting work, reload on restart and reconstruct on every
restore, rollback or failover with possible data loss. No old binary may bypass it.

| Source of a possible repeat | Include in the barrier |
|---|---|
| Durable work | Oban scheduled, executing, retry, rescue and manual rerun; outbox, callbacks, delayed messages, connector sync, memory replay and queued retains |
| Time and orchestration | cron, Planner, catch-up, scheduled tasks, board transitions, delegation, child chains, compute submissions, wake, checkpoint resume and approval continuations |
| Incoming events | webhooks, Mattermost events, bot reconnects, inbox redelivery, API/client retries, old links and buttons, manual or model resubmission under a fresh ID |
| Alternate senders | old leaders, gateway and SDK retries, scripts, import, migration, pilot rollback and the legacy sender; disable any path without an enforced gate |

1. Match independent intent records or trusted recipient receipts to the original stable logical
   key, source event or slot, subject, payer, target and tool version, canonical request digest,
   authority ceiling and checkpoint. Preserve attempts and first uncertainty time. A job ID,
   fresh key, restored approval, empty search, missing row or matching text proves neither novelty
   nor absence. If correlation or coverage is incomplete, hold the whole ambiguous scope, up to
   all writes. Persist a restricted incident record even with **no operation row**. Never fabricate
   a successful operation or authorize a replacement. A manual investigation can attach evidence
   or retire the source without sending; an operator cannot waive missing proof.
2. Invalidate possibly consumed `once` approvals. Mark uncertain dispatch `unknown`; cases requiring
   intervention stay `needs_human` (operation) and `needs_review` (outbox, if present). Block Engine
   continuation and retain the maximum §10 charge; if the reservation or payer is missing, freeze
   affected spending until reconciled. Retain the earliest unresolved age across transitions,
   retries, restarts and PITR using independent evidence; if age is unknown assume thresholds met.
   For **either** state and equivalent missing-row holds, stop pilot sends at **≥4 h** (§15) and
   raise an operations ticket at **≥24 h** (§14). Evaluate before reopening and continuously;
   deduplicate alerts, not the stop. During isolation record required notifications locally.
3. After isolation only, apply [§4.14](04-planes-and-contracts.md) and [chapter 9](09-registry-skills-mcp.md).
   Check each probe's current read authority within the original scope independently of write
   authority and of the viewer's current disclosure rights. No automatic probe for `none`, no
   substitute service credential. A trusted positive receipt can settle success without POST;
   inconclusive evidence keeps the hold. Do not expose arguments, links or results via API,
   history, cards or SSE replay to a revoked viewer. An authorized incident operator without
   content rights gets only safe ID, age and blocked status. Restored rights do not trigger retry.
4. Release only the proved binding under a durable conditional transition. Require proof of
   non-execution **and** exclusion of late acceptance for uncertain lost-window work before
   considering a resend; otherwise keep it blocked. Follow §4.14 retry bounds and original key,
   fresh approval if needed, current epoch, rights, budget and fresh `mutations:authorize`.
   Claim is admission, not effect. Strict effect-time exclusion requires recipient fencing.
   Neither a timeout nor the end of a key's retention window makes a new send safe.

## 13.9 Isolated restore drill

### 13.9.1 Schedule and scope

The drill runs automatically on `backup.drill.schedule` (default monthly), before every major
release, after a PostgreSQL major upgrade and after a change of `backup.target`. A platform admin can
start it on screen 20 (`POST /api/v1/admin/restore-drills`,
[12-installation.md](12-installation.md#1212-screen-20-install-and-settings)) or with
`kumoren restore --drill`. The drill uses the latest eligible base no later than the historical cut. Restore to `T` = start time minus
`backup.rpoTarget` / 2 (so it exercises PITR, not only the latest base backup) into
`backup.drill.namespace`. It runs steps 1–8 of 13.8.2 and then tears the namespace down. It never
runs step 9.
Freeze the incident clock and archive inventory at drill start. Exercise **two isolated legs**:
the requested historical T and, from that inventory only, the latest recoverable cut for RPO.
Run the same gates at each cut and report separate RTOs. Missing coverage of T fails the drill;
never substitute a newer cut. Inject WAL newer than T and verify historical rows stay absent
while the second leg proves the later frontier.

The drill namespace has a `ResourceQuota` initially sized from the minimal stand, created by the cluster-admin
step; the drill runs one hub replica, Hindsight, and a database restored from backup. It starts no
agent pods. Snapshot archives are read only for verification.
Before provisioning check measured database, WAL, staging and version sizes against remaining
quota and time budget for both legs; fail with required capacity rather than truncate the drill.

### 13.9.2 Verification

| Check | Pass condition |
|---|---|
| `DR-DB-01` hub restore | PITR completed to `T`; schemas `hub` and `oban` at the migration version recorded at `T` |
| `DR-DB-02` restore point | validate timeline and actual stop LSN for each leg (§13.9.1); compute RPO only by §13.10, never from a heartbeat |
| `DR-HS-01` Hindsight point | verify §13.6.3 inventories and tombstones at `T` plus current denies; split additionally proves contiguous prefix, exact tail coverage and replay convergence |
| `DR-JR-01` deletion replay | verify complete coverage through the protected head; forgotten items and descendants absent from delivery; check 20 examples (all if fewer) across recall, search and knowledge APIs, and all versions and markers for purged object keys in isolation |
| `DR-JR-02` revocation replay | verify all effective restrictions through the current head; for revoked samples no active grants, runnable work or resumable checkpoints |
| `DR-ID-01` identity re-check | every principal with an offline grant or a schedule has a status check result; `disabled`/`not_found` principals revoked |
| `DR-KEY-01` KEK access | §13.6.5 inventory across all retained bases and WAL; unwrap a sample per referenced KEK, including keys absent at T; hide an older key and require failure |
| `DR-KEY-02` signing key | a turn token signed with the restored signing key verifies against the restored JWKS |
| `DR-RD-01` reads | isolated synthetic principals and local authority fixtures exercise agent, conversation, approval, audit, registry, page and memory reads; allowed fixtures return expected values, denied or live-dependent ones disclose nothing; no break-glass bypass |
| `DR-RD-02` snapshots | for up to 20 non-erased agents (all if fewer; record empty sample at zero and still test fixtures), the head manifest exists in the object store and both archive digests match; recover a deliberately overwritten fixture by old version ID; verify signed mixed-ACL views in the hub without starting pods |
| `DR-RD-03` Git | the newest eligible Git bundle at or before T (ignore a newer export and test this case) verifies (`git bundle verify`) and its head commit matches the governed pages version at `T` or earlier; if no bundle existed yet, rebuild from the recovered permitted rows and compare the export; a missing expected bundle is a backup failure |
| `DR-Q-01` queues | Oban schemas readable; job counts by state and queue reported; no job executed (all queues paused); hub schedule definitions present |
| `DR-Q-02` replay barrier | report pending outbox, `needs_review`, `needs_human`, missing-row holds, earliest ages, spending holds, source coverage and stop/ticket decisions; no uncertain send runnable or spent approval reactivated |
| `DR-OUT-01` no real sends | egress proxy and NetworkPolicy counters show zero connections to Mattermost, MCP upstreams, model endpoints and any host outside the allow list; the `record` table lists what would have been sent |
| `DR-RTO-01` time | measure through completion of all verification gates, not just first successful read; separately report remaining blocked scopes |

First prove counters detect a labelled blocked probe to an isolated sink. Exclude only that control from DR-OUT-01; missing telemetry fails.
A failed check fails the drill. The report (`GET /api/v1/admin/restore-drills/{drill_id}/report`) is
JSON plus a printable HTML rendering, stored in `backup.target/drills/`. It lists each check, its
evidence, measured RPO and RTO against targets, recovery cut, protected head proof, lost window,
barrier inventory and unresolved cases by safe ID without payloads. Screen 20 shows the last drill result, the measured values and the
date of the last successful drill. An alert fires when no drill has passed within twice
`backup.drill.schedule`.

### 13.9.3 Drill states

| State | Meaning | Next |
|---|---|---|
| `queued` | accepted, waiting for the drill namespace to be free | `provisioning` |
| `provisioning` | release installed in isolated mode | `restoring` or `failed` |
| `restoring` | databases staged at the selected cut or eligible base | `replaying` or `failed` |
| `replaying` | journal replay and identity re-check | `verifying` or `failed` |
| `verifying` | checks of 13.9.2 | `passed` or `failed` |
| `passed` / `failed` | provisional report written | `teardown_pending` |
| `teardown_pending` | keep isolated; retry idempotent deletion, alert operator on first failure and retain lock | `torn_down` only after verified cleanup |
| `torn_down` | namespace objects deleted, restored volumes released | final |

Only one drill runs at a time. A second request returns `409 conflict` with the running `drill_id`.
Deny volume deletion and restart the controller: no green report or reuse until all copies,
credentials and volumes are gone. Resume by drill ID; never unlock by timeout alone.

## 13.10 RPO and RTO

### 13.10.1 Definitions

- **RPO** is the largest window of committed changes that a restore to the newest possible point
  can lose. It is measured as `T_incident − T_restored`, where `T_restored` is the commit time of
  the latest verified recoverable commit at or before the incident. In a drill the incident is
  **drill start**, not historical T (§13.9.1). Exclude later uploads. Missing evidence or
  inconsistent clocks fail measurement; never report negative loss or substitute a heartbeat.
- **RTO** is the time from the decision to restore to the moment the verification of 13.9.2 has
  passed and traffic can be opened. It excludes the time to decide and the time to obtain missing
  company secrets; the report states both separately if they occurred.

### 13.10.2 Targets and what drives them

| Part | Default target | Driven by |
|---|---|---|
| Hub and Oban | RPO ≤ `backup.rpoTarget` (15 min) | `backup.walArchiveTimeoutSeconds` (300 s) plus upload time; HA stand with synchronous standby: RPO 0 for a primary failure that does not destroy the standby |
| Hindsight | hub RPO | shared WAL; split must prove the same cut, replay time counts toward RTO |
| Acknowledged denies | RPO 0 for enforced restriction, not physical purge or availability | synchronous independent publication before ACK; unprovable head means no opening |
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
| Hub leader flapping | leader changes per hour; epoch increments | verify §4.11.2 backend idle limits, lock release and local lease expiry even with TCP open; inspect stale transactions; fence old senders, reconcile admitted claims under §4.14; epoch alone cannot retract them |
| Database primary lost | readiness red; CloudNativePG failover event or external DB alert | verify fencing, deny head and lossless promotion before resuming; possible loss requires 13.8, including the replay barrier |
| Database disk full | disk usage alert; write errors | extend the volume; check WAL archiving (a failing archive keeps WAL locally); fix `backup.target` access |
| WAL archiving stopped | WAL age alert > `backup.walArchiveTimeoutSeconds` × 2; `PO-BAK-01` | fix backup target credentials or network; RPO is growing; record the gap in the incident log |
| Oban queue grows, jobs not running | queue depth and job age alerts | check paused queues (after a drill or restore), leader health, executor errors; do not delete jobs; resume queues in the order of 13.8.2 |
| Agent pods do not wake | wake failure rate; pods stuck in `waking` | run postflight `PO-STOR-01` and `PO-RTC-01`, and preflight `PF-K8S-04`; check node pool, RuntimeClass and quota (`storage_class_unusable`, `quota_insufficient`) |
| Snapshot save failures | `save_failed` count; object store errors | check object store credentials and capacity; affected agents stay awake until saved or show unsaved state ([06-hermes-lifecycle.md](06-hermes-lifecycle.md#664-unsaved-state)) |
| Hindsight down | recall timeouts; `memory_unavailable` | skip recall, queue retain, allow logical forget only with the §13.6.6 deny gate, enforce tombstones before resuming recall; restart or use 13.8 |
| Model endpoint failing | gateway error rate per endpoint | no silent fallback; users see the error and may pick another allowed model; operator disables or fixes the endpoint |
| Duplicate outbound messages | duplicate reports or key collisions | stop senders, preserve receipts and apply 13.8.3; fixing the cause does not resolve earlier effects |
| Suspected credential leak | security report; unusual audit pattern | rotate per 13.5 first; filter audit by key id; revoke affected grants and principals |
| Signing key compromised | operator decision | `kumoren keys rotate turn-signing --revoke-old`; turns re-fetch tokens |
| Restore drill failed | drill status `failed`; alert | read the failing check; fix key access, backup target or journal gap; rerun; do not shorten retention until a drill passes |
| Upgrade stuck in migrate phase | data migration job discarded | read batch error; fix and resume, or roll back (13.4) |
| Accidental deletion by an admin | user report; audit | use authorized version recovery or explicit undo only where policy permits; never bypass a tombstone, erasure or replay barrier by copying old rows |
| Cluster lost | everything down | new cluster: cluster-admin step, install with the recorded values, restore (13.8) from `backup.target`; target RTO applies |

Each incident is recorded in the audit stream with start, end, actions and the runbook used.

## 13.12 Acceptance

1. `oban` is a schema of the hub database; the chart offers no separate queue database and
   `PF-DB-03` verifies both schemas.
2. A PITR of the hub database restores `hub` and `oban` to one point; a job and its state change
   are never restored separately.
3. `sameClusterAsHub=true` restores one cut. Reject `false` without all 13.6.3 proofs. Run
   the failure cases below before admitting a split topology.
4. The backup covers the hub database, Hindsight, the versioned bucket, Git bundles, the deny
   journal, protected head and configuration; the drill checks each.
5. An install without `backup.retention` is refused; no document or screen states a number of days.
6. A drill fails with `kms_unwrap_denied` when the restore identity lacks unwrap permission, and
   passes after the key administrator grants it.
7. A forget and a principal revocation made after the restore point are applied before any read
   check passes in a drill.
8. During a drill the egress counters to Mattermost, MCP upstreams and model endpoints are zero, and
   the `record` table lists the messages that would have been sent.
9. Each drill reports measured RPO and RTO; screen 20 shows them next to the targets.
10. Upgrade from `R−1` repeats every preflight and postflight check; rollback to `R−1` works without
    a restore only under the §13.4.1 compatibility barrier.
11. Every rotation in 13.5 completes without downtime of the hub, and old material is removed only
    after the new material is verified.
12. Each runbook row is exercised at least once before v1 in a game day on the HA stand.

### Failure fixtures for AT-B09

Run on synthetic installations before real data. Keep the test recipient and its counters in a
**separate database outside PITR**. Drive live test traffic only before isolation or after a
simulated real cutover, never by relaxing drill egress. Preserve counters across restarts.

- **DR-JR-01/02.** ACK a forget inside undo and a local grant revocation with the IdP still
  allowing access. Destroy the primary before segment rotation; restore before both events.
  Require zero disclosures, bytes, successful authorizations and calls under the revoked right.
  Repeat with no interior gap but the last body missing, a replayed older valid head, wrong
  installation, concurrent append at opening and unavailable head. No stale opening. Crash before
  publication, after publication before local commit and after commit before ACK. Retry by ID;
  prove no false success or rollback. Repeat with a healthy head and an eligible positive read.
- **DR-Q-02.** Commit once at the recipient, lose the reply, revoke, change leader and restore
  separately before intent creation (job already queued), before `once` consumption and after
  dispatch. Redeliver every source in 13.8.3, including a new-key submission. Assert one initial
  effect, zero extra sends or successful retry permits, no second charge, no Engine resume and
  zero forbidden probes or card/API/SSE bytes. Repeat without evidence, with a late arrival,
  expired key, ambiguous search and restored rights. Drop a request before acceptance as a
  negative control: zero effects, still no retry on silence. With write-only revocation a permitted
  read can establish success without sending; repeat with group loss despite a live team account,
  then disabled identity. Verify the viewer gate independently. Advance each hold alone across
  4 h and 24 h, including restart and PITR exactly at each threshold and missing age evidence.
- **DR-HS-01.** Interrupt a cross-database write in both directions. For split admission, delay
  `n`, acknowledge independent `n+1`, snapshot between them and replay twice. Repeat with a
  missing deletion, absent segment, snapshot newer than `T` and mismatched receipt. Assert the
  full inventory and absence of deleted descendants or a closed gate, never just equal maxima.
- **DR-RD-02.** Remove either exact archive version while a newer one exists, then mix generations.
  Refuse both; time and count bytes for a successful version-pinned pair on the target store.

## 13.13 Decision records

- [ADR-0029: Backup and restore topology](../adr/0029-backup-and-restore-topology.md) —
  revised B09 boundary and superseded alternatives.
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
