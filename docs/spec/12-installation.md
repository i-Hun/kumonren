# 12. Installation

Decisions: [ADR-0032](../adr/0032-install-checks-split-oidc-default.md) (B12),
[ADR-0011](../adr/0011-install-helm-without-operator.md). Building blocks: [§3.2](03-components.md#32-full-provenance-table).

- Default IdP is company OIDC; bundled Keycloak is optional.
- Install is namespace-scoped. The chart MUST NOT contain `CustomResourceDefinition`, `ClusterRole`,
  `ClusterRoleBinding`, `StorageClass`, `RuntimeClass`, `PriorityClass` or
  `MutatingWebhookConfiguration` objects (chart lint fails the build).
- Preflight checks external dependencies before release workloads; postflight checks in-cluster
  after. Both rerun on upgrade and rollback. CLI and Helm share one check list; the gate is in the hub.
- Class names are values proved by probes; nothing reads cluster-scoped objects.
- Undeclared egress, telemetry and update checks are off. `standard` delivery is mandatory; `offline` is optional.

## 12.3 Stands

Sizes follow [§14.3](14-performance-and-quality.md#143-per-dimension-capacity-of-the-agent-pool).

### 12.3.1 Minimal stand (pilot, up to about 100 users)

3 workers of 8 vCPU / 32 GB; every component 1 replica (`hub.replicas: 1`: restart = short outage, sessions resume from rows); PostgreSQL 16+ external or CNPG ×1;
S3 or SeaweedFS; 100 GB SSD; daily base backup, monthly drill. No failover or zero-downtime upgrade.

### 12.3.2 HA stand (production, about 1,000 users)

100–170 awake pods; ≥ 2 failure domains; control pool 4 nodes; agent pool per §14.3. Hub leader +
standby ([§4.11.2](04-planes-and-contracts.md#4112-leadership)), `PodDisruptionBudget` minAvailable 1; other
components ≥ 2. HA PostgreSQL with synchronous standby, PITR and a direct endpoint, or CNPG ×3;
Hindsight own database ([§13.6](13-operations-and-recovery.md#136-backup-topology-closes-b09));
versioned, replicated bucket; rolling upgrade ([§13.3](13-operations-and-recovery.md#133-upgrade)).

### 12.3.3 Single-node stand

`kumoren up` (Compose); rootless Podman executor, no Docker socket for the hub; local passwords only in `trial`.

## 12.4 Cluster-admin step (once, before the install)

`kumoren admin-step print --values my-values.yaml` prints manifests, never applies them. A1 namespaces (PF-K8S-02); A2
namespace `admin` RoleBinding for the installer (PF-K8S-03); A2b `kumoren-preflight` identity and
ConfigMaps `kumoren-checks`, `kumoren-evidence` per namespace; A3 quota and LimitRange sized
by `preset: pilot` or `production` (PF-K8S-04); A4 StorageClass (PO-STOR-01); A5 RuntimeClass (PO-RTC-01); A6 (only `database.mode: cloudnativepg`) CNPG operator + CRDs and
installer `create/get/list/watch/update/patch/delete` on `clusters.postgresql.cnpg.io`, `backups`,
`scheduledbackups` in the namespace (PF-DB-06); A7 ingress, NetworkPolicy CNI (PO-NET-01); A8 GPU plugin (PO-GPU-01); A9 drill
namespace ([§13.9](13-operations-and-recovery.md#139-isolated-restore-drill), DR-DB-01); A10 with
`vault.kekProvider: kms` restore-identity `unwrap` on the KEK, separate from the hub's grant ([§13.6.5](13-operations-and-recovery.md#1365-access-to-decryption-keys),
DR-KEY-01); A11 §13.6.6 authority outside both clusters (PO-HEAD-01).

## 12.5 Helm values reference

`values.schema.json` rejects unknown keys and types. (R) required; (C) conditionally required. Empty
or zero retention is rejected. Defaults:

- **Global.** `preset` pilot (pilot|production|single-node); `delivery.profile` standard|offline;
  `global.imageRegistry`, `global.imagePullSecrets` `[]` (C); `global.caBundle.configMap` adds, never
  replaces; `hub.host` (R); `hub.replicas` 1/2, max 2; `ingress.className`;
  `ingress.tls.secretName` (R; plain HTTP rejected in cluster mode); `networkPolicy.enabled`, `egress.proxy.enabled` true only;
  `egress.allowList` `[]`, narrows only; `telemetry.otlp.endpoint`; `telemetry.outbound`,
  `updateChecks.enabled`, `channels.mattermost.sendEnabled` false only; `ui.image` release pin; `ui.serve` hub|separate;
  `runtime.max_awake`; `runtime.max_concurrent_wakes` 20; `alerts.enabled` true (disabling requires
  `alerts.externalRules: true`; `PO-ALERT-01` stays); `alerts.queueDepth` 1000 (`compute_admit` 200).
- **Identity.** `idp.mode` oidc|keycloak; `idp.issuer`, `idp.clientId`, `idp.clientSecretRef` (C
  oidc); `idp.scopes` `openid profile email groups offline_access`; `idp.groupsClaim` groups;
  `idp.adminGroup` (R); `idp.auditorGroup`; `session.refreshMinutes` 15, `session.idleMinutes` 30,
  `absoluteHours` 10; `idp.status.adapter` oidc_refresh|keycloak_admin|http_webhook|none (none =
  background off); `idp.status.timeoutMs` 3000; `idp.status.cacheSeconds` 60 (max 300);
  `idp.status.testPrincipal` (C); `idp.status.disableTest.mode` `manual` (oidc), `admin_api` (keycloak);
  `idp.status.disableTest.timeoutS` 900; `idp.status.disableTest.maxAgeDays` 90;
  `idp.status.webhook.*` (C `http_webhook`): `idp.status.webhook.url` (mTLS bridge),
  `idp.status.webhook.clientCertSecret`; `background.idpDeferMax` 6h; `keycloak.enabled` false (set by `idp.mode: keycloak`);
  `keycloak.realmImport` built-in realm; `keycloak.database` `kumoren-keycloak`, never the hub's.
- **Data.** `database.mode` external|cloudnativepg|container; `database.url`,
  `database.passwordSecret`, `database.migrationSecret` (C); `database.directUrl` (C pooler,
  [§4.11.1](04-planes-and-contracts.md#4111-connection-classes)); `database.pool.size` 20;
  `hindsight.database.url` own database; `hindsight.replicas` 1;
  `hindsight.database.sameClusterAsHub` true; `database.cnpg.instances` 1/3, `database.cnpg.size` 50Gi,
  `database.cnpg.storageClass` = `storage.className`; `objectStore.mode` s3|seaweedfs|filesystem;
  `objectStore.endpoint`, `bucket` (C s3), `objectStore.region`; `objectStore.credentialsSecret`,
  `objectStore.backupSecret` (C S3 backup target, incl. bundled DB backups), `objectStore.restoreSecret`
  (C s3: `ListBucketVersions`, `GetObjectVersion`), `objectStore.purgeSecret` (C s3:
  `ListBucketVersions`, `DeleteObjectVersion`), `probeSecret` separate ([§11.8](11-company-infrastructure.md#118-object-storage));
  `objectStore.versioning` required (`warn` only for a disposable trial, never for permission
  errors); `storage.className` (R); `vault.kekProvider` `kms` (production), `secret` (pilot);
  `vault.kms.endpoint`, `vault.kms.keyId` (C kms; wrap/unwrap only); `vault.secret.name` (C secret).
- **Runtime.** One signed engine; read-only `config.yaml`; disposable `state.db`; no plugin loader.
  `runtime.images.global` chart digest; `runtime.runtimeClassName`;
  `runtime.resources.agent`/`runtime.resources.terminal` requests 250m/768Mi/2Gi, limits 1536Mi/5632Mi; `runtime.idle_timeout` 12m;
  `runtime.background_max` 2h; `runtime.turnTokenTtl` 180s; `workspace.max_bytes` 5Gi;
  `workspace.home_max_bytes` 512Mi; `snapshot.keep_generations` 10, `keep_days` 7;
  `compute.enabled` true; `compute.namespace` kumoren-compute; `compute.runtimeClassName`;
  `compute.gpu.enabled` false; `compute.allowedRegistries` `[global.imageRegistry]`;
  `modelGateway.replicas`, `mcpGateway.replicas` 1/2; `modelEndpoints` (no default model);
  `channels.mattermost.enabled` false; `channels.mattermost.url`, `.botTokenSecret` (C enabled);
  `approvals.deadlineMinutes` 30; `approvals.argumentsRetentionDays` 30; `audit.retention` (R).
- **Backup.** `backup.retention` (R, no default); `backup.schedule` `0 2 * * *`;
  `backup.walArchiveTimeoutSeconds` 300; `backup.rpoTarget` 15m; `backup.rtoTarget` 4h;
  `backup.target` `objectStore.bucket` + `backup/`; `backup.drill.schedule` monthly;
  `backup.drill.namespace` kumoren-drill; `recovery.authority` (R for protected deployments):
  independent HTTPS endpoint, installation ID, pinned trust, distinct identity references (§11
  O6a), never a backup prefix; `checks.waive` `{code, reason, expires}`, waivable checks only; `checks.timeoutSeconds` 600 (excl. PO-IDP-02 steps 3–5).

## 12.6 Preflight (external, before install)

- **Installer** (`check-installer`; release chart ships `./check-installer -f my-values.yaml`, kubectl
  and Helm only; also inside `kumoren install`; mandatory before plain Helm): a
  `SelfSubjectAccessReview` per required verb/resource per target namespace (incl. hooks, Secrets);
  CNPG dry run as this caller; missing or inconclusive permission stops. Writes the scrubbed
  result to `kumoren-checks`, bound to caller, namespace, chart/values digests, revision and a
  single-use run ID; Helm rejects a missing, mismatched or expired (10 min) result. Serialize per
  release namespace; never mount the kubeconfig in a pod. Owns PF-K8S, PF-VAL, PF-DB-06, PF-UPG.
- **Probe Job** (`pre-install,pre-upgrade` hook, identity A2b): Role grants only `get` on named
  inputs and CA ConfigMap (`resourceNames`) and `get,patch` on `kumoren-checks`; no other API
  rights. Failed read or patch fails the Job; if the report cannot be written, stderr names
  denied subject, verb, resource, namespace.
- Absent feature or bundled endpoint → `not_applicable` (neither pass nor waiver); PO-DEP-01
  repeats it after provisioning. A 403 names verb, resource, namespace. W = waivable.

- PF-K8S-01: server version = current or two previous minor releases.
- PF-K8S-02: A2b `kumoren-checks` marker readable per target namespace; no cluster Namespace GET.
- PF-K8S-03: access review allows each needed verb per namespace.
- PF-K8S-04: quota and LimitRange admit the preset (W).
- PF-VAL-01: schema valid, required keys set, no secrets in plain values.
- PF-SEC-01: every `*Secret`/`*Ref` name and key exists, nonempty; Job sees only `objectStore.probeSecret`.
- PF-DNS-01, PF-CA-01: hosts resolve from the namespace; TLS trusted with system store + `global.caBundle`.
- PF-IDP-01: discovery loads, `issuer` matches exactly, JWKS loads, `authorization_code` and `refresh_token` grants.
- PF-IDP-02: client accepted; `https://<hub.host>/auth/callback` does not return `invalid_redirect_uri`.
- PF-IDP-03: admin's token from `kumoren preflight --idp-login` (never the disable fixture) has `idp.groupsClaim`, `idp.adminGroup` (W).
- PF-IDP-04: adapter `health()` passes (W: background off).
- PF-DB-01…03: TLS, PostgreSQL ≥ 16; `pgvector`, `pgcrypto`, `uuid`; §11.7 roles, no `queue_db_split`.
- PF-DB-04: pooler `url` needs `directUrl`; there an advisory lock survives two transactions and a `NOTIFY` arrives.
- PF-DB-05…07: separate Hindsight database; CNPG API + dry run; `archive_mode` or `--confirm-external-pitr` (W trial).
- PF-S3-01: put/get/list/delete under `kumoren-preflight/<run>/`, multipart initiate and abort.
- PF-S3-02: `GetBucketVersioning` = Enabled + round trip below (W: disposable `trial` only).
- PF-S3-03: hub-path host, TLS, signed request; role-to-prefix policy.
- PF-KMS-01: probe data key wrap and unwrap.
- PF-MOD-01: `GET /v1/models` answers; tool calling/streaming recorded; failure marks the endpoint unusable, not the install (W).
- PF-MM-01: bot token valid, server version supported, WebSocket upgrade passes (W).
- PF-OFF-01 (`delivery.profile: offline`, even with registry settings missing): local registry, every digest present, internal endpoints only.
- PF-UPG-01: path from R−1 or allowed minor; no pending contract migration; signed §18 matrix, pinned contract digests, mixed R/R−1 consumers; signed rollback set retained locally offline.

S3 evidence: hub image in probe mode, signed owner policy per bucket checking every §11.8 allow
and deny, never a live key; missing or stale evidence fails. Round trip: two versions at one key
(both IDs and digests), delete marker, paginate `ListObjectVersions`, read older by ID, delete
all by ID, relist to exhaustion; require zero versions and markers. Incomplete listing or
cleanup fails. A trial without versioning reports historical steps unavailable, not passed.
Result `passed`, `passed_with_waivers` or `failed`; failure stops before release workloads.

## 12.7 Postflight (in-cluster, after install)

Helm `post-install,post-upgrade` hook or `kumoren postflight`, as the hub service account; probe
objects (`kumoren.dev/probe=true`) are always deleted.

### 12.7.1 Checks (W = waivable)

- PO-REL-01, PO-SEC-01: digests match the signed manifest (§16.5.3); copied run or altered config fails.
- PO-DEP-01: deferred 12.6 checks pass on generated settings.
- PO-DB-01: one database, atomic bridge, `queue_db_split` rejected, migrations current.
- PO-DB-02: exactly one leader; epoch increases on handoff; standby not Ready; §4.11.2 idle limit and watchdog enforced.
- PO-STOR-01: 1 GiB PVC binds in 120 s; pod writes, fsyncs, reads 256 MiB.
- PO-RTC-01: per set RuntimeClass a probe pod starts and its sandbox self-test passes.
- PO-NET-01, PO-POD-01: §11, [§6.3.3](06-hermes-lifecycle.md#633-checks).
- PO-OBJ-01: scoped hub handle transfer; zero bytes on revoked handle; no S3 secrets or direct access.
- PO-GW-01: two clients race one shared allowance; one-token test yields reservation and settlement rows (W: live completion only, no endpoint).
- PO-GW-02: MCP gateway Ready; unknown scope refused.
- PO-KC-01: realm imported, discovery reachable, groups claim in test login.
- PO-IDP-01: `health()`; uncached `status(testPrincipal)` = `active` with groups (W).
- PO-IDP-02: 12.7.3.
- PO-JOB-01: probe job runs, uploads; finish joined exactly once (W if `compute.enabled: false`).
- PO-GPU-01: with `compute.gpu.enabled` probe sees the GPU.
- PO-MM-01: posts and reconciles by operation key; in `record` mode verifies no transmission.
- PO-HEAD-01: 13.6.6.
- PO-BAK-01: WAL upload and read-back via independent backup/restore processes; base backup; journal object.
- PO-ALERT-01: fresh collector samples for this candidate (WAL age, drill status, queue depth, job age).
- PO-OUT-01: no undeclared attempt, even blocked, outside labelled probes.

PO-ALERT-01/PO-OUT-01 evidence: signed company summaries via `kumoren-evidence`, bound to cluster,
namespace, release digest, run ID and interval. Export explicit empty queue and never-run drill
states; missing series are not zero. Missing, stale or incomplete coverage fails within
`checks.timeoutSeconds`.

### 12.7.2 Gate

Runs are stored in `install_checks` (`run_id`, `phase`, `release_digest`, `started_at`,
`finished_at`, `result`; rows `code`, `status`, `detail`, `duration_ms`, `waiver`). Kubernetes
readiness ≠ admission and never waits for a post hook. The hub admits users and wakes agents only
when postflight of the running digest, installation, generation and config with matching
preflight is `passed` or `passed_with_waivers`; until then platform admins see the install screen,
others a maintenance page. Background needs PO-IDP-01/02
([§5.6.4](05-identity-and-security.md#564-install-time-check-and-no-adapter)); a waived disable
test means `interactive_only` (refuse triggers, retries, continuations, scheduled work); a
confirmed false active fails the generation: recover with adapter `none`, explicit waivers and
both phases rerun. Missing or expired waivers close admission. The installer conditionally
patches the serving selector; a stale resourceVersion, concurrent config change or mismatched
endpoints close candidate admission and reconcile to the previous generation or maintenance.
Upgrades never promote a failed candidate.

### 12.7.3 `IdpStatus` disable test

Reject a human, operator or non-allowlisted `(iss, sub)` before mutation; never elevate the
read-only status adapter. Disable a dedicated test account (`disableTest.mode: admin_api` via Keycloak admin API; `manual`
shows "Disable the account `<sub>` in your IdP now" in screen and CLI and waits for confirmation); poll uncached `status()` every 10 s.
Bound each of steps disable, detect, cleanup by `timeoutS`. Pass on `disabled`/`not_found`, else
`adapter_does_not_detect_disable`; missing confirmation is `idp_disable_test_timeout`. Persist
cleanup before disabling and restore the account after any outcome; cleanup failure blocks
promotion, pages the identity owner and never clears the original failure. Kill the Job after
disable: recovery must not reuse the revoked token. Hook timeout ≥ `3 × timeoutS +
checks.timeoutSeconds`; test at 600 and 900 s and one second before the deadline; the default
5-minute Helm hook must not be hit. Mandatory at install; on upgrade repeated when adapter,
issuer or webhook URL changes or after `maxAgeDays`, else `health()`/`status()` only.

## 12.8 One scenario for CLI and Helm

`kumoren install` = `helm upgrade --install`: schema → preflight (hook Job `kumoren-preflight`) → Helm →
expand (`kumoren-migrate`: Job on install, `pre-upgrade` hook after preflight on upgrade) → postflight
(Job `kumoren-postflight`, `post-install`/`post-upgrade` hook) → gate (Helm `--wait` checks pod
health only). `helm install --no-hooks` leaves `awaiting_checks`; the admin API cannot replace a missing hook. Upgrade adds
PF-UPG-01 and repeats every check (§13.3).
CLI exit codes: 0, 10 waivers, 20 preflight, 30 Helm, 40 postflight, 50 timeout; JSON report
`--report report.json` has the admin API structure.

## 12.9 Compose profiles (single node)

`kumoren up --profile <name>` renders `compose.yaml` from the same values schema: `trial`, `dev`
(adapters in `record` mode), `single-node`. Compose replaces PVC/RuntimeClass probes with a volume
write test and an optional `runsc` probe container. No default model; the test fake model
endpoint is never in a release image. The same gates apply. The local runner uses a mutually
authenticated API, binds each request to job, attempt, approved image and limits, rejects replay,
host mounts and socket forwarding, and repeats PO-NET-01 and PO-OBJ-01, else execution stays off.
Production needs the same collector evidence bound to host and project; `trial`/`dev` without
monitoring show `PO-ALERT-01` `not_applicable` and cannot certify a company deployment.

## 12.10 Offline and air-gapped install

`kumoren bundle --version <release> --out kumoren-<release>.tar` packs charts (`.tgz` with digests),
every image by digest, weights, caches baked in with `HF_HUB_OFFLINE=1`, manifest, signatures and
realm export; `bundle verify`; `kumoren bundle push --registry registry.example.internal/kumoren`
copies images by digest; then set `delivery.profile: offline`, registry, pull secrets, CA bundle in
`values.yaml`. Nothing downloads at run time.
Profiles follow [§16.3](16-acceptance-and-release.md#163-independent-install-scenarios); never substitute one
profile's results for the other; an online mirror alone does not select `offline`. `bundle verify`
applies §16.5.3 revocation evidence before trusting the signature. PF-OFF-01 and
PO-OUT-01 verify mirrors and silence. Job images come only from `compute.allowedRegistries`; upgrades use a new bundle.

## 12.11 Install error catalogue

Code (check): fix. One stable, additive code per failed check; screen, CLI and API show the same code and fix.

- `k8s_version_unsupported` (PF-K8S-01): upgrade cluster or use older release.
- `namespace_missing` (PF-K8S-02): cluster admin runs `kumoren admin-step print` (A1).
- `installer_rights_insufficient` (PF-K8S-03): apply printed RoleBinding; report lists missing verbs.
- `quota_insufficient` (PF-K8S-04): raise quota (A3) or smaller preset.
- `values_invalid`, `retention_unset` (PF-VAL-01): fix values, secrets into `Secret`; set retention.
- `secret_missing` (PF-SEC-01): create the Secret.
- `dns_unresolved` (PF-DNS-01): fix DNS or value.
- `tls_untrusted` (PF-CA-01): add issuing CA to `global.caBundle.configMap`.
- `idp_discovery_failed` (PF-IDP-01): correct `idp.issuer`; enable code and refresh grants.
- `idp_client_rejected` (PF-IDP-02): register `https://<hub.host>/auth/callback`; rotate secret.
- `idp_groups_claim_missing` (PF-IDP-03): add groups mapper; admin into `idp.adminGroup`.
- `idp_status_unreachable` (PF-IDP-04, PO-IDP-01): open egress, check webhook cert; background off.
- `adapter_does_not_detect_disable` (PO-IDP-02): switch to `keycloak_admin`/`http_webhook` or fix IdP revocation; rerun; 12.7.2 recovery.
- `idp_disable_test_timeout` (PO-IDP-02): finish cleanup, rerun from active; raise `timeoutS`.
- `db_unreachable` (PF-DB-01): fix URL, Secret, firewall; PostgreSQL 16+.
- `db_extension_missing` (PF-DB-02): DBA installs extension in Hindsight database.
- `db_role_invalid` (PF-DB-03, PO-DB-01): separate owner, migration, serving credentials.
- `db_direct_url_required`, `db_session_not_stable` (PF-DB-04): point `directUrl` at the primary, no pooler/proxy.
- `hindsight_db_shared` (PF-DB-05): separate database.
- `cnpg_operator_missing` (PF-DB-06): install operator (A6) or `database.mode: external`.
- `db_pitr_unconfirmed` (PF-DB-07): enable PITR or attach restore evidence.
- `s3_access_denied` (PF-S3-01…03, PO-DEP-01): fix only that policy (§11.8); never bucket-wide.
- `s3_versioning_off` (PF-S3-02): enable versioning.
- `s3_version_probe_failed` (PF-S3-01…02): clean that prefix, repeat.
- `s3_hub_unreachable` (PF-S3-03): fix endpoint, CA, path style, region; never pod access.
- `object_gate_failed` (PO-OBJ-01): admission closed; fix grants, proxy, NetworkPolicy.
- `kms_unavailable` (PF-KMS-01): grant wrap/unwrap on `vault.kms.keyId`.
- `model_endpoint_unusable` (PF-MOD-01, PO-GW-01): fix endpoint; never silently replaced.
- `mcp_gateway_unavailable` (PO-GW-02): admission closed; fix readiness, scope policy.
- `gpu_probe_failed` (PO-GPU-01): fix device plugin, RuntimeClass, pool; no GPU jobs.
- `attestation_invalid` (PF-SEC-01, PO-SEC-01): rerun; never accept inherited or unsigned report.
- `mattermost_unreachable` (PF-MM-01, PO-MM-01): fix token or proxy; channels off.
- `offline_image_missing` (PF-OFF-01): rerun `kumoren bundle push`.
- `alert_scrape_unverified` (PO-ALERT-01): repair scrape, repeat postflight.
- `upgrade_path_invalid` (PF-UPG-01): supported path, §13.4 barrier.
- `image_digest_mismatch` (PO-REL-01): check mirroring/admission mutation; redeploy.
- `migration_incomplete` (PO-DB-01): inspect Job logs; re-run.
- `leadership_invalid` (PO-DB-02): check direct URL; runbook 13.11.
- `storage_class_unusable` (PO-STOR-01): correct `storage.className`.
- `runtime_class_unusable` (PO-RTC-01): existing RuntimeClass or empty.
- `network_policy_not_enforced` (PO-NET-01): enforcing CNI.
- `agent_boundary_violation` (PO-POD-01): agents off; report defect.
- `keycloak_not_ready` (PO-KC-01): check Keycloak logs and database.
- `compute_probe_failed` (PO-JOB-01): check compute Role and quota.
- `recovery_proof_missing` (PO-HEAD-01): admission closed; repair authority, repeat.
- `backup_pipeline_inactive` (PO-BAK-01): fix backup credentials and target.
- `outbound_traffic_detected` (PO-OUT-01): defect: block and report.
- `checks_timeout` (any): report names slow check; rerun.

## 12.12 Screen 20: install and settings

Check runs with fixes, settings (read-only: change via values and upgrade), last drill with
measured RPO/RTO against targets; without `platform.manage` → `403 forbidden`; secrets masked. API:
`GET /api/v1/admin/checks?phase=preflight|postflight&release=current`; `POST /api/v1/admin/checks:run`
(`Idempotency-Key`) → `202` `run_id`; `GET /api/v1/admin/checks/{run_id}[/report]`, i.e.
`GET /api/v1/admin/checks/{run_id}/report` (= CLI `--report`); `GET /api/v1/admin/dependencies`;
`GET /api/v1/admin/settings`; `POST /api/v1/admin/restore-drills` → `202` `drill_id`;
`GET /api/v1/admin/restore-drills/{drill_id}[/report]`.

## 12.14 Test on a clean namespace without cluster-admin

Namespace `admin` only; external PostgreSQL, S3 and OIDC; no cluster-scoped create in the API
audit log; first user admitted. Negatives: missing CNPG operator, wrong StorageClass, non-revoking
IdP, pooler without `directUrl`.

## 12.15 Acceptance

1. Chart lint and 12.14 pass.
2. CLI and Helm reports on identical values have identical codes, order and decisions on fixed
   fixtures (excl. timestamps, durations, run IDs).
3. `--no-hooks`, wrong class names or a non-revoking IdP keep the gate closed; the admin API alone cannot unlock.
4. With `idp.mode: oidc` no Keycloak object exists; bundled mode requires PO-DEP-01, PO-DB-01, PO-KC-01.
5. Undeclared egress fails both profiles; `offline` fails on any missing mirror.
6. Each §11.8 action denied separately on bundled and external stores: named role/action failure,
   no admission, no live data access by probes, clean rerun after repair.
7. With `alerts.enabled: true`, removing each alert series, using external rules or scraping only the previous release fails
   `PO-ALERT-01` despite healthy pods; restored samples pass via CLI and Helm.
8. R−1 upgrade lists each check as run, not applicable or waived (reason, expiry).
9. Missing `backup.retention` yields `retention_unset`; every 12.11 code has a negative test; the
   screen shows the same codes and fixes as the CLI.
