# 12. Installation

Decisions: [ADR-0032](../adr/0032-install-checks-split-oidc-default.md) (B12),
[ADR-0011](../adr/0011-install-helm-without-operator.md). Building blocks: [§3.2](03-components.md#32-full-provenance-table).

- Default IdP is company OIDC; bundled Keycloak is optional.
- Install is namespace-scoped. The chart MUST NOT contain CRD, ClusterRole(Binding), StorageClass,
  RuntimeClass, PriorityClass or webhook objects (lint fails the build).
- Preflight checks external dependencies before release workloads; postflight checks in-cluster
  after. Both rerun on upgrade and rollback. CLI and Helm share one check list; the gate is in the hub.
- Class names are values proved by probes; nothing reads cluster-scoped objects.
- Undeclared egress, telemetry and update checks are off. `standard` delivery is mandatory; `offline` is optional.

## 12.3 Stands

Sizes follow [§14.3](14-performance-and-quality.md#143-per-dimension-capacity-of-the-agent-pool).

### 12.3.1 Minimal stand (pilot, up to about 100 users)

3 workers of 8 vCPU / 32 GB; every component 1 replica; PostgreSQL 16+ external or CNPG ×1;
S3 or SeaweedFS; 100 GB SSD; daily base backup, monthly drill. No failover or zero-downtime upgrade.

### 12.3.2 HA stand (production, about 1,000 users)

100–170 awake pods; ≥ 2 failure domains; control pool 4 nodes; agent pool per §14.3. Hub leader +
standby ([§4.11.2](04-planes-and-contracts.md#4112-leadership)), PDB minAvailable 1; other
components ≥ 2. HA PostgreSQL with synchronous standby, PITR and a direct endpoint, or CNPG ×3;
Hindsight own database ([§13.6](13-operations-and-recovery.md#136-backup-topology-closes-b09));
versioned, replicated bucket; rolling upgrade ([§13.3](13-operations-and-recovery.md#133-upgrade)).

### 12.3.3 Single-node stand

`kumoren up` (Compose); rootless Podman executor, no Docker socket for the hub; local passwords only in `trial`.

## 12.4 Cluster-admin step (once, before the install)

`kumoren admin-step print` prints manifests, never applies them. A1 namespaces (PF-K8S-02); A2
namespace `admin` RoleBinding for the installer (PF-K8S-03); A2b `kumoren-preflight` identity and
ConfigMaps `kumoren-checks`, `kumoren-evidence` per namespace; A3 quota and LimitRange
(PF-K8S-04); A4 StorageClass (PO-STOR-01); A5 RuntimeClass (PO-RTC-01); A6 CNPG operator and
verbs (PF-DB-06); A7 ingress, NetworkPolicy CNI (PO-NET-01); A8 GPU plugin (PO-GPU-01); A9 drill
namespace ([§13.9](13-operations-and-recovery.md#139-isolated-restore-drill), DR-DB-01); A10
restore-identity `unwrap` ([§13.6.5](13-operations-and-recovery.md#1365-access-to-decryption-keys),
DR-KEY-01); A11 §13.6.6 authority outside both clusters (PO-HEAD-01).

## 12.5 Helm values reference

`values.schema.json` rejects unknown keys and types. (R) required; (C) conditionally required. Empty
or zero retention is rejected. Defaults:

- **Global.** `preset` pilot (pilot|production|single-node); `delivery.profile` standard|offline;
  `global.imageRegistry`, `global.imagePullSecrets` (C); `global.caBundle.configMap` adds, never
  replaces; `hub.host` (R); `hub.replicas` 1/2, max 2; `ingress.className`;
  `ingress.tls.secretName` (R); `networkPolicy.enabled`, `egress.proxy.enabled` true only;
  `egress.allowList` narrows only; `telemetry.otlp.endpoint`; `telemetry.outbound`,
  `updateChecks.enabled`, `channels.mattermost.sendEnabled` false only; `ui.serve` hub|separate;
  `runtime.max_awake`; `runtime.max_concurrent_wakes` 20; `alerts.enabled` true (else
  `alerts.externalRules`; `PO-ALERT-01` stays); `alerts.queueDepth` 1000 (`compute_admit` 200).
- **Identity.** `idp.mode` oidc|keycloak; `idp.issuer`, `idp.clientId`, `idp.clientSecretRef` (C
  oidc); `idp.scopes` `openid profile email groups offline_access`; `idp.groupsClaim` groups;
  `idp.adminGroup` (R); `idp.auditorGroup`; `session.refreshMinutes` 15, `idleMinutes` 30,
  `absoluteHours` 10; `idp.status.adapter` oidc_refresh|keycloak_admin|http_webhook|none (none =
  background off); `idp.status.timeoutMs` 3000; `idp.status.cacheSeconds` 60 (max 300);
  `idp.status.testPrincipal` (C); `idp.status.disableTest.mode` manual|admin_api;
  `idp.status.disableTest.timeoutS` 900; `idp.status.disableTest.maxAgeDays` 90;
  `idp.status.webhook.*` (C); `background.idpDeferMax` 6h; `keycloak.database` never the hub's.
- **Data.** `database.mode` external|cloudnativepg|container; `database.url`,
  `database.passwordSecret`, `database.migrationSecret` (C); `database.directUrl` (C pooler,
  [§4.11.1](04-planes-and-contracts.md#4111-connection-classes)); `database.pool.size` 20;
  `hindsight.database.url` own database; `hindsight.replicas` 1;
  `hindsight.database.sameClusterAsHub` true; `database.cnpg.instances` 1/3, `size` 50Gi;
  `objectStore.mode` s3|seaweedfs|filesystem; `objectStore.credentialsSecret`, `backupSecret`,
  `restoreSecret`, `purgeSecret`, `probeSecret` separate ([§11.8](11-company-infrastructure.md#118-object-storage));
  `objectStore.versioning` required; `storage.className` (R); `vault.kekProvider` kms|secret.
- **Runtime.** One signed engine; read-only `config.yaml`; disposable `state.db`; no plugin loader.
  `runtime.resources.agent`/`terminal` 250m/768Mi/2Gi; `runtime.idle_timeout` 12m;
  `runtime.background_max` 2h; `runtime.turnTokenTtl` 180s; `workspace.max_bytes` 5Gi;
  `workspace.home_max_bytes` 512Mi; `snapshot.keep_generations` 10, `keep_days` 7;
  `compute.enabled` true; `compute.allowedRegistries`; `modelEndpoints` (no default model);
  `approvals.deadlineMinutes` 30; `approvals.argumentsRetentionDays` 30; `audit.retention` (R).
- **Backup.** `backup.retention` (R, no default); `backup.schedule` `0 2 * * *`;
  `backup.walArchiveTimeoutSeconds` 300; `backup.rpoTarget` 15m; `backup.rtoTarget` 4h;
  `backup.drill.schedule` monthly; `backup.drill.namespace` kumoren-drill; `recovery.authority`
 ; `checks.waive` `{code, reason, expires}`, waivable checks only; `checks.timeoutSeconds` 600.

## 12.6 Preflight (external, before install)

The installer client (`check-installer`) runs access reviews and writes a bound single-use result
(10 min), never mounting a kubeconfig in a pod. The `pre-install,pre-upgrade` hook Job probes externals as A2b. Absent features are
`not_applicable`; PO-DEP-01 repeats them for bundled services. A 403 names verb, resource, namespace.

Checks (W waivable): PF-K8S-01…04 (04 W); PF-VAL-01; PF-SEC-01; PF-DNS-01; PF-CA-01; PF-IDP-01 discovery;
PF-IDP-02 client; PF-IDP-03 groups (W); PF-IDP-04 adapter (W); PF-DB-01 PostgreSQL ≥ 16; PF-DB-02 `pgvector`;
PF-DB-03 roles, no `queue_db_split`; PF-DB-04 direct session; PF-DB-05 separate Hindsight database; PF-DB-06
CNPG; PF-DB-07 PITR or `--confirm-external-pitr` (W trial); PF-S3-01…03 incl. version round trip, zero residue; PF-KMS-01; PF-MOD-01
(W); PF-MM-01 (W); PF-OFF-01; PF-UPG-01. S3 evidence uses the hub image and signed owner policy, never a live key; stale evidence fails.
Result `passed`, `passed_with_waivers` or `failed`; failure stops before release workloads.

## 12.7 Postflight (in-cluster, after install)

Helm `post-install,post-upgrade` hook or `kumoren postflight`, as the hub service account; probe
objects (`kumoren.dev/probe=true`) are always deleted.

### 12.7.1 Checks

PO-REL-01 signed digests; PO-SEC-01; PO-DEP-01; PO-DB-01 one database, atomic bridge; PO-DB-02 one leader;
PO-STOR-01 1 GiB PVC binds in 120 s; PO-RTC-01; PO-NET-01; PO-POD-01 ([§6.3.3](06-hermes-lifecycle.md#633-checks));
PO-OBJ-01; PO-GW-01; PO-GW-02; PO-KC-01; PO-IDP-01 (W); PO-IDP-02; PO-JOB-01; PO-GPU-01; PO-MM-01; PO-HEAD-01; PO-BAK-01;
PO-ALERT-01 fresh collector samples; PO-OUT-01 no undeclared attempt.

### 12.7.2 Gate

The hub admits users and wakes agents only when postflight of the running digest and config is
`passed` or `passed_with_waivers`. Background needs PO-IDP-01/02
([§5.6.4](05-identity-and-security.md#564-install-time-check-and-no-adapter)); a waived disable
test means `interactive_only` (no triggers, retries or schedules); a confirmed false active fails the
generation: recover with adapter `none`, explicit waivers and both phases rerun. The installer
conditionally patches the serving selector; a race closes admission. Upgrades never promote a failed candidate.

### 12.7.3 `IdpStatus` disable test

Disable a dedicated test account; poll uncached `status()` every 10 s up to `timeoutS`. Pass on
`disabled`/`not_found`, else `adapter_does_not_detect_disable`; persist cleanup before disabling and restore the account after any outcome. Missing confirmation
is `idp_disable_test_timeout`. Hook timeout ≥ `3 × timeoutS + checks.timeoutSeconds`.
Mandatory at install; repeated when the adapter or issuer changes or after `maxAgeDays`.

## 12.8 One scenario for CLI and Helm

`kumoren install` = `helm upgrade --install`: schema → preflight → Helm → expand → postflight → gate. `--no-hooks` leaves `awaiting_checks`; the admin API cannot replace a missing hook. Upgrade adds
PF-UPG-01 and repeats every check (§13.3).
CLI exit codes: 0, 10 waivers, 20 preflight, 30 Helm, 40 postflight, 50 timeout.

## 12.9 Compose profiles (single node)

`trial`, `dev` (adapters in `record` mode), `single-node`. No default model. The same gates apply; the local runner uses a mutually
authenticated API and repeats PO-NET-01 and PO-OBJ-01, else execution stays off.

## 12.10 Offline and air-gapped install

`kumoren bundle`, `bundle verify`, `bundle push` carry all digests, weights and caches; nothing downloads at run time.
Profiles follow [§16.3](16-acceptance-and-release.md#163-independent-install-scenarios); PF-OFF-01 and
PO-OUT-01 verify mirrors and silence. Job images come only from `compute.allowedRegistries`; upgrades use a new bundle.

## 12.11 Install error catalogue

One stable, additive code per failed check, identical in screen, CLI and API: `k8s_version_unsupported`, `namespace_missing`,
`installer_rights_insufficient`, `quota_insufficient`, `values_invalid`, `retention_unset`,
`secret_missing`, `dns_unresolved`, `tls_untrusted`, `idp_discovery_failed`,
`idp_client_rejected`, `idp_groups_claim_missing`, `idp_status_unreachable`,
`adapter_does_not_detect_disable`, `idp_disable_test_timeout`, `db_unreachable`,
`db_extension_missing`, `db_role_invalid`, `db_direct_url_required`, `db_session_not_stable`,
`hindsight_db_shared`, `cnpg_operator_missing`, `db_pitr_unconfirmed`, `s3_access_denied`,
`s3_versioning_off`, `s3_version_probe_failed`, `s3_hub_unreachable`, `object_gate_failed`,
`kms_unavailable`, `model_endpoint_unusable`, `mcp_gateway_unavailable`, `gpu_probe_failed`,
`attestation_invalid`, `mattermost_unreachable`, `offline_image_missing`,
`alert_scrape_unverified`, `upgrade_path_invalid`, `image_digest_mismatch`,
`migration_incomplete`, `leadership_invalid`, `storage_class_unusable`, `runtime_class_unusable`,
`network_policy_not_enforced`, `agent_boundary_violation`, `keycloak_not_ready`,
`compute_probe_failed`, `recovery_proof_missing`, `backup_pipeline_inactive`,
`outbound_traffic_detected`, `checks_timeout`.

## 12.12 Screen 20: install and settings

Check runs, settings, last drill; without `platform.manage` → `403 forbidden`; secrets masked. API:
`GET /api/v1/admin/checks`; `POST /api/v1/admin/checks:run` (`Idempotency-Key`) → `202` `run_id`;
`GET /api/v1/admin/checks/{run_id}[/report]` (= CLI `--report`); `GET /api/v1/admin/dependencies`;
`GET /api/v1/admin/settings`; `POST /api/v1/admin/restore-drills` → `202` `drill_id`.

## 12.14 Test on a clean namespace without cluster-admin

Namespace `admin` only; external PostgreSQL, S3 and OIDC; no cluster-scoped create in the API
audit log; first user admitted. Negatives: missing CNPG operator, wrong StorageClass, non-revoking
IdP, pooler without `directUrl`.

## 12.15 Acceptance

1. Chart lint and 12.14 pass; CLI and Helm reports match.
2. `--no-hooks`, wrong class names or a non-revoking IdP keep the gate closed.
3. With `idp.mode: oidc` no Keycloak object exists; bundled mode requires PO-DEP-01, PO-DB-01, PO-KC-01.
4. Undeclared egress fails both profiles; `offline` fails on any missing mirror.
5. Denied §11.8 actions or missing alert series block admission; R−1 upgrade lists each check.
6. Missing `backup.retention` yields `retention_unset`; every 12.11 code has a negative test.
