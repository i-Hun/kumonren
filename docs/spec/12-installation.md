# 12. Installation

Purpose. This chapter specifies how a company installs Kumoren by itself: the minimal and the
highly available stand, every Helm value an operator sets, the single-node Compose profile, the
optional offline (air-gapped) bundle, and the two families of install checks. Preflight checks external
dependencies before anything is created; postflight checks in-cluster objects after the release
exists. Both run again on every upgrade. The CLI and plain Helm run one scenario with identical
readiness checks, and every failure maps to a code in one install error catalogue. The chapter
closes review **B12** together with [ADR-0032](../adr/0032-install-checks-split-oidc-default.md).

## 12.1 Building blocks and provenance

| Building block | Provenance |
|---|---|
| Helm | Helm — adopt — https://github.com/helm/helm |
| Kumoren umbrella chart, values schema, hooks | own, no reference |
| Installer modes `kumoren preflight`, `install`, `postflight`, `bundle`, `admin-step` of the hub release | own, no reference |
| Docker Compose (single-node mode) | Docker Compose — adopt — https://github.com/docker/compose |
| Kubernetes (Jobs, PVC, RuntimeClass, NetworkPolicy, ResourceQuota, API discovery) | Kubernetes — adopt — https://github.com/kubernetes/kubernetes |
| CloudNativePG (option, bundled database) | CloudNativePG — adopt — https://github.com/cloudnative-pg/cloudnative-pg |
| SeaweedFS (option, bundled object store) | SeaweedFS — adopt — https://github.com/seaweedfs/seaweedfs |
| Keycloak (option, bundled IdP) | Keycloak — adopt — https://github.com/keycloak/keycloak |
| OpenID Connect discovery and refresh | OpenID Connect Core 1.0 — adopt — https://openid.net/specs/openid-connect-core-1_0.html |
| oidcc (discovery and token checks in preflight) | oidcc — adopt — https://github.com/erlef/oidcc |
| PostgreSQL client checks (`Postgrex`) | Postgrex — adopt — https://hexdocs.pm/postgrex/ |
| OCI image layout for the offline bundle | OCI Image Spec — adopt — https://github.com/opencontainers/image-spec |
| `IdpStatus` adapter and its disable test | own, no reference ([chapter 5](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check)) |

Comparisons with installers of other platforms are in [../references.md](../references.md); they
are not repeated here.

## 12.2 Principles

1. **Company OIDC is the default identity provider.** The chart talks to the company's OIDC issuer.
   The bundled Keycloak is an option for companies without an OIDC IdP and for the trial profile; it
   is never required (owner decision 3, [ADR-0032](../adr/0032-install-checks-split-oidc-default.md)).
2. **No cluster-admin rights at install time.** The core has no CRDs and no ClusterRole
   ([ADR-0011](../adr/0011-install-helm-without-operator.md)). Everything that needs cluster scope is
   a separate, printed **cluster-admin step** done once, before the install, by the person who owns
   the cluster.
3. **External before, in-cluster after.** A check that needs an object of this release (Keycloak of
   this chart, a probe PVC, a probe pod) cannot run before the release exists. Such checks are
   postflight checks. A check of something that exists independently of the release (IdP, DNS,
   endpoints, CA, S3, database, quotas) is a preflight check and runs before any release workload is created.
4. **Class names are values, verified by probes.** A namespace-scoped identity cannot read
   cluster-scoped `StorageClass` and `RuntimeClass` objects. The operator passes their names in
   values. Postflight proves they work by creating a probe PVC and a probe pod. Nothing lists
   cluster-scoped objects.
5. **One scenario, two front ends.** `kumoren install` and `helm upgrade --install` execute the same
   check list in the same image. The final gate lives in the hub, not in the tool, so skipping Helm
   hooks cannot skip checks (12.8).
6. **Readiness means something.** The hub does not admit users or enable agents until the
   postflight report of the running release digest is `passed` (or `passed_with_waivers`).
7. **Deny undeclared egress** even on an online install. Telemetry and update checks are off.
   `standard` is mandatory in v1; `offline` is an additional delivery claim (12.10).

## 12.3 Stands

Three stand shapes are supported from one code base
([../architecture.md#3-two-deployment-modes-from-one-code-base](../architecture.md#3-two-deployment-modes-from-one-code-base)).
Node counts for production are the floor computed in
[14-performance-and-quality.md](14-performance-and-quality.md) (ADR-0031): every dimension (CPU,
memory, pods per node, IP addresses, storage) is computed separately, the maximum is taken, and
system reserve and HA are added. The tables below are the installation view of those numbers, not
an independent estimate.

### 12.3.1 Minimal stand (pilot, up to about 100 users)

| Item | Minimal stand |
|---|---|
| Purpose | pilot team (about 10 people) and early waves up to about 100 accounts; also the stand for the independent install test of [chapter 16](16-acceptance-and-release.md) |
| Kubernetes | one cluster, one namespace `kumoren`, optional second namespace `kumoren-compute` |
| Nodes | 3 worker nodes of 8 vCPU / 32 GB (one may be shared with other workloads if quota allows); CPU ceiling of 16 agent pods per node at a 0.5 vCPU pod request |
| Hub | 1 replica (`hub.replicas: 1`); a restart is a short outage, sessions resume from rows |
| Model gateway, MCP gateway, egress proxy, web | 1 replica each |
| Database | external PostgreSQL 16+ (recommended) or bundled CloudNativePG with 1 instance and WAL archiving via the hub backup process |
| Object store | company S3-compatible bucket (recommended) or bundled SeaweedFS with 1 volume server |
| IdP | company OIDC IdP; bundled Keycloak only if none exists |
| Storage | 100 GB SSD class for the database and bundled services |
| Compute plane | `kubernetes` executor in `kumoren-compute`, no GPU nodes required |
| Backup | WAL archive and daily base backup; restore drill monthly |
| Not provided | hub failover, zero-downtime upgrade |

### 12.3.2 HA stand (production, about 1,000 users)

| Item | HA stand |
|---|---|
| Purpose | the company profile for about 1,000 accounts and 100–170 awake agent pods at peak |
| Kubernetes | one cluster, namespaces `kumoren` and `kumoren-compute`, nodes in at least two failure domains |
| Control nodes | dedicated pool for hub, gateways, egress proxy, Hindsight and web: at least 3 nodes; require 4 for a 1,000-user installation ([chapter 14](14-performance-and-quality.md), [ADR-0031](../adr/0031-capacity-sizing.md)) |
| Agent nodes | dedicated pool sized by chapter 14; at 0.5 vCPU per pod and 8 vCPU nodes the floor is 7–11 nodes for 100–170 pods before reserve and HA |
| Compute nodes | separate pool in `kumoren-compute`, sized by the team compute quotas; GPU nodes only if the company buys them |
| Hub | 2 replicas, one leader and one standby ([04-planes-and-contracts.md#4112-leadership](04-planes-and-contracts.md#4112-leadership)); `PodDisruptionBudget` minAvailable 1 |
| Model gateway, MCP gateway, egress proxy, web | 2+ replicas each, spread across failure domains |
| Database | external HA PostgreSQL 16+ with synchronous standby and PITR, or bundled CloudNativePG with 3 instances; a direct (non-pooled) endpoint for leadership and `LISTEN` |
| Hindsight database | own database, on the same PostgreSQL cluster (default) or a separate one ([13-operations-and-recovery.md](13-operations-and-recovery.md#136-backup-topology-closes-b09)) |
| Object store | company S3-compatible storage with versioning and a second location or replicated bucket |
| IdP | company OIDC IdP with an `IdpStatus` adapter that passes the disable test |
| Backup | continuous WAL archive, base backup daily, object store versioning, restore drill monthly and before every major release |
| Upgrade | rolling, without downtime for interactive users (13.3) |

### 12.3.3 Single-node stand

| Item | Single-node stand |
|---|---|
| Purpose | trial, development, very small teams (about 50–100 users at most) |
| Runtime | `docker compose` on one host (`kumoren up`) or the all-in-one trial image |
| Hub | 1 instance |
| Executor | `local`: rootless Podman with cgroup limits; the hub never gets the Docker socket |
| Database | bundled PostgreSQL container with a named volume |
| Object store | filesystem driver on a local volume, or SeaweedFS |
| IdP | company OIDC, or bundled Keycloak; local password accounts only in the `trial` profile ([05-identity-and-security.md#53-principals](05-identity-and-security.md#53-principals)) |
| Backup | `kumoren backup` to a directory or S3; the same restore drill as in cluster mode, in a second Compose project |

## 12.4 Cluster-admin step (once, before the install)

The install itself runs as a namespace-scoped identity. Everything below needs cluster scope and is
done once by the cluster administrator. `kumoren admin-step print --values my-values.yaml` prints
the exact manifests and commands for review; the command never applies them itself.

| # | Item | Why | Checked by |
|---|---|---|---|
| A1 | Create namespaces `kumoren` and, if compute is enabled, `kumoren-compute` | the chart is namespace-scoped | preflight `PF-K8S-02` |
| A2 | Bind the built-in `admin` ClusterRole to the installer identity through a `RoleBinding` in each namespace | Helm creates Deployments, Services, Roles inside the namespace | preflight `PF-K8S-03` (installer client, 12.6) |
| A2b | Provision `kumoren-preflight`, its scoped Role and RoleBinding and `kumoren-checks` ConfigMap and a separate `kumoren-evidence` ConfigMap for signed postflight inputs in each release namespace, including drills | independent probe identity; default SA remains unprivileged | report write and named reads (12.6) |
| A3 | `ResourceQuota` and `LimitRange` sized by the chosen preset (`preset: pilot` or `production`) | a full namespace fails pod creation late and badly | preflight `PF-K8S-04` |
| A4 | Ensure a `StorageClass` exists and tell the operator its name | namespace identities cannot read it | postflight `PO-STOR-01` (probe PVC) |
| A5 | Optional: create `RuntimeClass` objects (gVisor or Kata) and tell the operator their names | stronger isolation of `terminal` and job pods | postflight `PO-RTC-01` (probe pod) |
| A6 | Only with `database.mode: cloudnativepg`: install the CloudNativePG operator and its CRDs, and grant the installer `create/get/list/watch/update/patch/delete` on `clusters.postgresql.cnpg.io`, `backups`, `scheduledbackups` in the namespace | the chart contains only namespaced CNPG resources; CRDs are cluster-scoped | preflight `PF-DB-06` (API discovery and server-side dry run) |
| A7 | Ingress controller or Gateway API implementation, and a CNI that enforces `NetworkPolicy` | the hub relies on default-deny policies | postflight `PO-NET-01` |
| A8 | Optional: GPU device plugin on compute nodes | GPU jobs only | postflight `PO-GPU-01` if `compute.gpu.enabled` |
| A9 | Create the drill namespace `backup.drill.namespace` with a `ResourceQuota` starting at the minimal stand; recheck actual size per §13.9.1 and the same `RoleBinding` as A2 | the isolated restore drill installs a second release there ([13-operations-and-recovery.md#139-isolated-restore-drill](13-operations-and-recovery.md#139-isolated-restore-drill)) | first drill, check `DR-DB-01` |
| A10 | With `vault.kekProvider: kms`: ask the company's key administrator to grant `unwrap` on the KEK to the restore identity (service account of the drill and restore runner), separate from the hub's own grant | backups hold wrapped keys only; restore is impossible without the KEK ([13-operations-and-recovery.md#1365-access-to-decryption-keys](13-operations-and-recovery.md#1365-access-to-decryption-keys)) | drill check `DR-KEY-01` (`kms_unwrap_denied`) |
| A11 | For protected deployments, security provisions §13.6.6 outside both clusters; cluster admin binds O6a identity references to the designated workloads and installs trust pins separately | neither backup restore nor Helm can create or replace the authoritative head | `PO-HEAD-01` |

The chart never contains `CustomResourceDefinition`, `ClusterRole`, `ClusterRoleBinding`,
`StorageClass`, `RuntimeClass`, `PriorityClass` or `MutatingWebhookConfiguration` objects. A chart
lint test fails the build if any appears.

## 12.5 Helm values reference

The chart ships a JSON schema (`values.schema.json`); Helm rejects unknown keys and wrong types
before any check runs. "Required" means the schema or preflight refuses the install without it.
"Cond." means required when the named condition holds. Values shown in chapters 4–7 are repeated
here as the single reference.

### 12.5.1 Global, images, network

| Key | Default | Required | Meaning |
|---|---|---|---|
| `preset` | `pilot` | no | `pilot`, `production` or `single-node`; selects replica counts, resource requests and the quota checked in preflight |
| `delivery.profile` | `standard` | no | `standard` or `offline`, independent of stand, IdP and bundled services; reject a profile not in the signed release |
| `global.imageRegistry` | release registry | cond. (offline) | registry prefix for every image, including subcharts |
| `global.imagePullSecrets` | `[]` | cond. (private registry) | pull secrets used by every pod, including agent and job pods created by the hub |
| `global.caBundle.configMap` | `""` | cond. (company CA) | ConfigMap with PEM certificates **added** to the system trust store of every component and of agent and job pods; never replaces the system store |
| `hub.host` | none | yes | public host name of the web UI and the API |
| `hub.replicas` | 1 (`pilot`), 2 (`production`) | no | hub replicas; more than 2 is rejected in v1 |
| `ingress.className` | `""` | cond. | ingress class; empty means the cluster default |
| `ingress.tls.secretName` | none | yes | TLS secret for `hub.host`; plain HTTP is rejected in cluster mode |
| `networkPolicy.enabled` | `true` | no | default-deny policies for every component; require enforcement for both distribution profiles; no waiver |
| `egress.proxy.enabled` | `true` | no | v1 requires true; reject false before rendering |
| `egress.allowList` | `[]` | no | platform-wide allowed domains; team and job lists narrow, never widen |
| `telemetry.otlp.endpoint` | `""` | no | company OTLP collector; empty means no export |
| `telemetry.outbound` | `false` | no | must stay `false` in both delivery profiles; nothing is sent to the project |
| `ui.image` | release pin | no | pinned `kumoren-ui` image; its bundle is copied into the hub pod by an init container ([chapter 17](17-web-ui.md)) |
| `ui.serve` | `hub` | no | `hub` (hub serves the bundle) or `separate` (static container behind the same host) |
| `channels.mattermost.sendEnabled` | `false` | no | bootstrap record mode only; reject true. Upgrades never seed or overwrite the durable runtime switch (§15.6.5); admission and stop fences always dominate |
| `runtime.max_awake` | preset | no | upper bound of awake agent pods; sized in [chapter 14](14-performance-and-quality.md) |
| `runtime.max_concurrent_wakes` | 20 | no | wake-ups started in parallel (wake rate limiter), smooths the morning burst |
| `alerts.enabled` | `true` | no | deploy the §14.7 rules; disabling requires `alerts.externalRules: true` |
| `alerts.externalRules` | `false` | no | operator supplies equivalent rules; does not waive `PO-ALERT-01` |
| `alerts.queueDepth` | 1000 | no | available jobs per queue for `KumorenObanQueueDepth` (200 for `compute_admit` by default) |
| `updateChecks.enabled` | `false` | no | offline requires `false`; no runtime access to the feed in either profile |

### 12.5.2 Identity

| Key | Default | Required | Meaning |
|---|---|---|---|
| `idp.mode` | `oidc` | no | `oidc` = company IdP (default); `keycloak` = bundled Keycloak |
| `idp.issuer` | none | cond. (`oidc`) | issuer URL; discovery document must be reachable from the namespace |
| `idp.clientId` | none | cond. (`oidc`) | client registered at the company IdP |
| `idp.clientSecretRef` | none | cond. (`oidc`) | `Secret` name and key holding the client secret |
| `idp.scopes` | `openid profile email groups offline_access` | no | `offline_access` is needed by the `oidc_refresh` adapter |
| `idp.groupsClaim` | `groups` | no | claim with group names used for team binding |
| `idp.adminGroup` | none | yes | IdP group of platform admins |
| `idp.auditorGroup` | none | no | IdP group of security auditors |
| `session.refreshMinutes` | 15 | no | OIDC refresh interval of browser sessions ([ADR-0022](../adr/0022-background-start-check-and-revocation.md)) |
| `session.idleMinutes` | 30 | no | idle limit of a browser session |
| `session.absoluteHours` | 10 | no | absolute limit of a browser session |
| `idp.status.adapter` | `oidc_refresh` | no | `oidc_refresh`, `keycloak_admin`, `http_webhook` or `none`; `none` starts with background disabled |
| `idp.status.timeoutMs` | 3000 | no | timeout of `status()` |
| `idp.status.cacheSeconds` | 60 | no | max 300; only where §5 permits reuse, never in place of a required fresh check |
| `idp.status.testPrincipal` | none | cond. (adapter not `none`) | `iss` and `sub` of a dedicated non-human, unprivileged test account used by postflight |
| `idp.status.disableTest.mode` | `manual` (`oidc`), `admin_api` (`keycloak`) | no | how the test account is disabled in the disable test (12.7.3) |
| `idp.status.disableTest.timeoutS` | 900 | no | how long postflight waits for the disable to become visible |
| `idp.status.disableTest.maxAgeDays` | 90 | no | an upgrade re-runs the disable test when the last pass is older |
| `idp.status.webhook.url` | none | cond. (`http_webhook`) | company bridge endpoint, mTLS |
| `idp.status.webhook.clientCertSecret` | none | cond. (`http_webhook`) | client certificate for the bridge |
| `background.idpDeferMax` | `6h` | no | longest deferral of a background start when the IdP is unavailable |
| `keycloak.enabled` | `false` | no | bundled Keycloak; set automatically by `idp.mode: keycloak` |
| `keycloak.realmImport` | built-in realm | no | realm with the groups claim mapper and the hub client |
| `keycloak.database` | `kumoren-keycloak` | cond. (`keycloak`) | database for Keycloak; never the hub database |

### 12.5.3 Data

| Key | Default | Required | Meaning |
|---|---|---|---|
| `database.mode` | `external` | no | `external`, `cloudnativepg` (bundled, operator pre-installed) or `container` (single node only) |
| `database.url` | none | cond. (`external`) | connection URL of the hub database (schemas `hub` and `oban`); may point at a transaction-mode pooler |
| `database.directUrl` | none | cond. (`url` is a pooler) | direct URL to the primary for leadership and `LISTEN` ([04-planes-and-contracts.md#4111-connection-classes](04-planes-and-contracts.md#4111-connection-classes)) |
| `database.passwordSecret` | none | cond. (`external`) | `Secret` with the hub role password |
| `database.migrationSecret` | none | cond. (`external`) | isolated migration Job login with §11.7 owner assumption; generated separately when bundled; never available to preflight or serving roles |
| `database.pool.size` | 20 | no | transactional pool per hub replica |
| `hindsight.database.url` | none | cond. (`external`) | Hindsight's **own** database; may be on the same PostgreSQL cluster |
| `hindsight.replicas` | 1 | no | single active service with persistent external state; disclose memory outage on restart even on HA; test queue and catch-up (§13), never claim uninterrupted recall |
| `hindsight.database.sameClusterAsHub` | `true` | no | false blocks admission without §13.6.3 contiguous snapshot and replay proof; selects the restore-point method ([ADR-0029](../adr/0029-backup-and-restore-topology.md)) |
| `database.cnpg.instances` | 1 (`pilot`), 3 (`production`) | no | bundled CloudNativePG instances |
| `database.cnpg.storageClass` | `storage.className` | no | StorageClass of the bundled database volumes |
| `database.cnpg.size` | `50Gi` | no | volume size per instance |
| `objectStore.mode` | `s3` | no | `s3`, `seaweedfs` (bundled) or `filesystem` (single node) |
| `objectStore.endpoint` | none | cond. (`s3`) | S3 endpoint URL |
| `objectStore.bucket` | none | cond. (`s3`) | bucket for snapshots, artifacts, logs, uploads, skill bundles, the knowledge Git store (journal under `backup.target`) |
| `objectStore.region` | `""` | no | region if the store needs one |
| `objectStore.credentialsSecret` | none | cond. (`s3`) | serving hub identity only, current objects (11.8) |
| `objectStore.backupSecret` | none | cond. (S3 backup target) | isolated hub backup writer, target prefix only; required also for bundled database backups to S3 |
| `objectStore.restoreSecret` | none | cond. (`s3`) | isolated hub restore identity: `ListBucketVersions`, `GetObjectVersion` |
| `objectStore.purgeSecret` | none | cond. (`s3`) | isolated hub erasure identity: `ListBucketVersions`, `DeleteObjectVersion` |
| `objectStore.probeSecret` | none | cond. (`s3`) | hub-image probe only; versioning status and disposable test prefix per bucket |
| `objectStore.versioning` | `required` | no | required for pilot and production; `warn` only for a disposable trial, never for permission errors |
| `storage.className` | none | yes (cluster) | StorageClass name for every PVC the chart creates and for the probe PVC |
| `vault.kekProvider` | `kms` (`production`), `secret` (`pilot`) | no | key encryption key provider ([05-identity-and-security.md#5112-envelope-encryption](05-identity-and-security.md#5112-envelope-encryption)) |
| `vault.kms.endpoint` | none | cond. (`kms`) | KMS plugin endpoint |
| `vault.kms.keyId` | none | cond. (`kms`) | KEK id; the hub needs wrap and unwrap permissions only |
| `vault.secret.name` | none | cond. (`secret`) | `Secret` holding the KEK |

### 12.5.4 Runtime, compute, models, tools, channels

Install one engine. Pin the signed digest; upgrades require the rollout gate, never an automatic
upstream update. Mount the hub-rendered `config.yaml` read-only under `KUMOREN_HOME`; `state.db`
is disposable local SQLite, never a checkpoint or snapshot input. Skills are data, not executable
extensions. No alternate engine, third-party runtime hooks or plugin loader is installed.

| Key | Default | Required | Meaning |
|---|---|---|---|
| `runtime.images.global` | chart's runtime image digest | no | global agent image (Kumoren Engine, Gleam/BEAM OTP); teams pin through the UI, not values |
| `runtime.runtimeClassName` | `""` | no | RuntimeClass for agent pods; empty means the cluster default; verified by probe pod |
| `runtime.resources.agent` | requests: 250m, 768Mi, 2Gi; limits: memory 1536Mi, ephemeral-storage 5632Mi | no | Kubernetes CPU, memory and ephemeral-storage requests and limits; with terminal total 0.5 vCPU; validate pod and container peaks per §14.3 |
| `runtime.resources.terminal` | requests: 250m, 768Mi, 2Gi; limits: memory 1536Mi, ephemeral-storage 5632Mi | no | same resource fields; allocation does not enable a team shell, which is disabled in v1 |
| `runtime.idle_timeout` | `12m` | no | idle time before an agent sleeps (§6) |
| `runtime.background_max` | `2h` | no | longest time a background process keeps a pod awake without a turn |
| `runtime.turnTokenTtl` | `180s` | no | turn token lifetime; validate against the canonical §5 token table |
| `workspace.max_bytes` | `5Gi` | no | workspace limit per agent |
| `workspace.home_max_bytes` | `512Mi` | no | `KUMOREN_HOME=/home/agent/.kumoren` limit |
| `snapshot.keep_generations` | 10 | no | kept snapshot manifests per agent |
| `snapshot.keep_days` | 7 | no | one kept manifest per day for this many days |
| `compute.enabled` | `true` | no | compute plane |
| `compute.namespace` | `kumoren-compute` | cond. (`compute.enabled`) | namespace of job pods |
| `compute.runtimeClassName` | `""` | no | RuntimeClass for job pods; verified by probe pod |
| `compute.gpu.enabled` | `false` | no | GPU job classes |
| `modelGateway.replicas` | 1 / 2 | no | model gateway replicas; the gateway is mandatory in the company profile |
| `modelEndpoints` | `[]` | no | OpenAI-compatible endpoints registered at install; may be empty. There is **no default model**; users pick an allowed model explicitly ([10-models-and-compute.md](10-models-and-compute.md)) |
| `mcpGateway.replicas` | 1 / 2 | no | MCP gateway replicas |
| `compute.allowedRegistries` | `[global.imageRegistry]` | no | nonempty registry allow-list for job images, restricted to internal mirrors offline |
| `channels.mattermost.enabled` | `false` | no | Mattermost channel adapter |
| `channels.mattermost.url` | none | cond. (`enabled`) | Mattermost server URL |
| `channels.mattermost.botTokenSecret` | none | cond. (`enabled`) | bot token; moved into the vault at first start |
| `approvals.deadlineMinutes` | 30 | no | default approval deadline |
| `approvals.argumentsRetentionDays` | 30 | no | retention of unmasked approval arguments |
| `audit.retention` | none | yes | audit retention; a setting, not a promise |

### 12.5.5 Backup and checks

| Key | Default | Required | Meaning |
|---|---|---|---|
| `backup.retention` | none | yes | how long backups, WAL, non-current object versions and Git bundles are kept. A setting, not a promise of a number of days (owner decision 5; [13-operations-and-recovery.md#137-retention](13-operations-and-recovery.md#137-retention)) |
| `backup.schedule` | `0 2 * * *` | no | base backup schedule |
| `backup.walArchiveTimeoutSeconds` | 300 | no | upper bound of WAL segment age, drives RPO |
| `recovery.authority` | none | protected deployments | independent HTTPS endpoint, installation ID, pinned trust and distinct identity references per §11 O6a; never a backup prefix |
| `backup.target` | `objectStore.bucket` with prefix `backup/` | no | where database backups and journal archive copies go; a separate bucket or location is recommended |
| `backup.rpoTarget` | `15m` | no | RPO the restore drill must meet |
| `backup.rtoTarget` | `4h` | no | RTO the restore drill must meet |
| `backup.drill.schedule` | `monthly` | no | automatic isolated restore drill |
| `backup.drill.namespace` | `kumoren-drill` | cond. (cluster) | isolated namespace for drills; created by the cluster-admin step |
| `checks.waive` | `[]` | no | list of `{code, reason, expires}`; only checks marked waivable in 12.6–7; every waiver is audited and shown on the admin screen |
| `checks.timeoutSeconds` | 600 | no | cumulative automatic run budget excluding the separately timed PO-IDP-02 steps 3–5 |

A values file that sets any key whose meaning says "a setting, not a promise" to an empty or zero
value is rejected: retention cannot be implied.

## 12.6 Preflight (external, before install)

Both paths have two actors. On Kubernetes run the following before installing or upgrading:

1. **Installer (human or CI).** `kumoren install` invokes the same client check shipped in the
   release chart as `./check-installer -f my-values.yaml` (kubectl and Helm only, mandatory before
   plain Helm). Use the release kube-context for discovery, namespaced ConfigMap and quota reads, and a
   `SelfSubjectAccessReview` per required verb/resource in each target namespace, including hooks
   and Secret access. Run the CNPG server dry run as this caller, never in the Job. A missing or
   inconclusive permission stops here. Write the scrubbed client result to `kumoren-checks`, bound
   to caller, namespace, chart and values digests, release revision and a fresh single-use run ID.
   Pass that ID to Helm; reject a missing, mismatched or expired (10 min) result. Serialize per
   release namespace. Never mount the installer's kubeconfig in a pod.
2. **Probe.** `kumoren preflight` runs the client check and launches the same hub-image Job as
   the Helm `pre-install,pre-upgrade` hook. The Job uses A2b, not the default SA or installer.
   Its Role grants `get` only on named probe inputs and CA ConfigMap (`resourceNames`) and
   `get,patch` on `kumoren-checks`. Supply nonsecret values and the client run ID in the Job spec.
   Verify the client result, test external endpoints from the namespace and patch the combined
   report without secret values. A failed read or patch fails the Job. Record denied subject,
   verb, resource and namespace in stderr if the report cannot be written. No other API rights.

The client owns PF-K8S, PF-VAL, PF-DB-06 and PF-UPG; the Job owns remaining probes. The CLI
install uses the chart hook once, not a second standalone Job. No release dependency is required.

**Applicability precedes waivers.** Evaluate per target, including mixed installations. Record
`not_applicable` with mode and reason for an absent feature or a bundled endpoint at PF time;
this is neither a pass nor a waiver. A missing required external value fails `PF-VAL-01`.

| Preflight codes | Apply before install | Required counterpart after provisioning |
|---|---|---|
| K8S-01…04, VAL-01, SEC-01 | Kubernetes only for K8S; validate all profiles and operator-supplied secrets | check generated secrets with their consumers; storage and runtime classes only via PO-STOR/RTC |
| DNS-01, CA-01 | pre-existing hosts only, including external ingress DNS if supplied | PO-DEP-01: DNS and TLS for generated hosts and ingress before use |
| IDP-01…04 | company OIDC; 04 only with adapter | Keycloak: PO-KC-01 repeats discovery, client, test login and groups; PO-IDP-01/02 for status |
| DB-01…05, DB-07 | external only | CNPG or local container: PO-DEP-01 repeats 01…05 with provisioned DSNs; check WAL for CNPG, no external PITR attestation |
| DB-06 | CNPG operator discovery and dry run only | PO-DB-01/02 for every database mode |
| S3-01…03 | each external S3 data and backup bucket | SeaweedFS: PO-DEP-01 repeats all three; local filesystem: local write/read/delete instead |
| KMS, MOD, MM, OFF, UPG | configured external KMS, registered external models, enabled messenger, offline profile and upgrade respectively | bundled endpoints repeat applicable probes in PO-DEP-01 |

A 403 reports the missing verb, resource and namespace, not a request for cluster-admin.

| Code | Check | Pass condition | Waivable |
|---|---|---|---|
| `PF-K8S-01` | Kubernetes version | server version within the supported window (current and two previous minor releases) | no |
| `PF-K8S-02` | namespaces | read the A2b `kumoren-checks` marker in each target namespace (compute only if enabled); no cluster-scoped Namespace GET | no |
| `PF-K8S-03` | installer rights | installer-side `SelfSubjectAccessReview` allows each verb the chart needs in each namespace; no cluster-scoped object reads; discovery and self-review use the standard authenticated API permissions | no |
| `PF-K8S-04` | quota | `ResourceQuota` and `LimitRange` admit the preset (requests of all components plus the agent pod budget of the preset); namespace quota only, not CNI availability (§14.3.3) | yes |
| `PF-VAL-01` | values schema | values validate; required keys present; no secrets in plain values | no |
| `PF-SEC-01` | referenced secrets | validate all operator `*Secret`/`*Ref` names and nonempty keys; validate migration credentials via database-owner attestation bound to Secret name and revision and live S3 references via storage-owner attestation of Secret name, revision and nonempty keys, not a client read, probe Job sees only `objectStore.probeSecret` for S3 | no |
| `PF-DNS-01` | DNS | `hub.host`, IdP issuer host, database hosts, object store host, model endpoint hosts, Mattermost host resolve from the namespace | no |
| `PF-CA-01` | CA bundle | TLS handshakes to IdP, object store, model endpoints and Mattermost succeed with the system store plus `global.caBundle`; failures name the host and the missing issuer | no |
| `PF-IDP-01` | OIDC discovery | discovery document of `idp.issuer` loads; `issuer` matches exactly; JWKS loads; `authorization_code` and `refresh_token` grants supported | no |
| `PF-IDP-02` | OIDC client | a client-credentials or token-introspection probe proves `clientId`/secret are accepted; redirect URI `https://<hub.host>/auth/callback` registered (checked by an authorization request that must not return `invalid_redirect_uri`) | no |
| `PF-IDP-03` | groups claim | the installing administrator’s token (never the disable fixture) (from `kumoren preflight --idp-login`, a one-time device or browser login) contains `idp.groupsClaim` and `idp.adminGroup` | yes (then the admin group is verified at first login) |
| `PF-IDP-04` | `IdpStatus` adapter reachability | `health()` passes: refresh endpoint reachable (`oidc_refresh`), admin API reachable with the service account (`keycloak_admin`), webhook answers over mTLS (`http_webhook`) | yes (then background starts disabled) |
| `PF-DB-01` | database reachability | `database.url` connects with TLS; PostgreSQL 16 or newer | no |
| `PF-DB-02` | extensions | `pgvector` available in the Hindsight database; `pgcrypto` and `uuid` functions available | no |
| `PF-DB-03` | roles and schemas | verify §11.7 by catalog and signed database-owner evidence: isolated migrator can assume the non-login owner for both schemas; runtime cannot assume it, create schemas or bypass policies; neither is superuser; reject a separate Oban database (`queue_db_split`) | no |
| `PF-DB-04` | direct endpoint | if `database.url` is a pooler, `database.directUrl` is set; on it an advisory lock survives two transactions and a `NOTIFY` is received | no |
| `PF-DB-05` | Hindsight database | `hindsight.database.url` connects and is a **different database** from the hub database | no |
| `PF-DB-06` | CloudNativePG prerequisites | with `database.mode: cloudnativepg`: API discovery shows `postgresql.cnpg.io/v1`; a server-side dry run of the `Cluster` object succeeds in the namespace | no |
| `PF-DB-07` | backup readiness of external database | WAL archiving reported on (`archive_mode`), or the operator attaches current restore evidence with `--confirm-external-pitr` | disposable trial only |
| `PF-S3-01` | hub probe access | put, get, compare, list and delete under `kumoren-preflight/<run>/`; initiate and abort a multipart upload; remove every test version and marker | no |
| `PF-S3-02` | version recovery and erasure | `GetBucketVersioning` = Enabled; run the two-version round trip below, including negative isolation checks | disabled versioning only in disposable `trial` |
| `PF-S3-03` | hub path and role policy | validate host, TLS and signed request from the hub probe; verify the role-to-prefix policy report below | no |
| `PF-KMS-01` | KMS | with `vault.kekProvider: kms`: wrap and unwrap of a probe data key succeed | no |
| `PF-MOD-01` | model endpoints | each endpoint in `modelEndpoints` answers `GET /v1/models`; tool calling and streaming are probed and recorded as capabilities; failures mark the endpoint unusable, not the install | yes |
| `PF-MM-01` | Mattermost | with channels enabled: bot token valid, server version supported, WebSocket upgrade passes the proxy | yes |
| `PF-OFF-01` | offline consistency | required for `delivery.profile: offline` even if registry settings are missing: require local registry, every release digest present, internal endpoints only, telemetry and update checks off | no |
| `PF-UPG-01` | upgrade path | on upgrade only: current release is R−1 or the same major's earlier minor that the release notes allow; no pending contract migration of an older release; verify §13.4.1 and §18.8.3 including snapshot format, reject unsafe `--atomic` | no |

**S3 evidence.** Use the hub image in probe mode, never a CLI with a live key. For each external
bucket the storage owner supplies a signed policy evaluation bound to the actual role IDs, effective
policies, bucket, prefix map and release inputs. Check each allowed action in 11.8 and denials
outside scope, including historical access by serving, writes by restore, reads by purge and
live data access by probe. Evaluate the actual log, artifact and result keys from §10. A policy
allowing only top-level `artifacts/` for outputs must fail, not pass on a disposable probe.
Reject missing, stale or inconclusive evidence. Validate generated
identities after provisioning in `PO-DEP-01`. Live roles are used only in their own workloads.
For a restore installation probe the destination, not the read-only source. Check the source
restore policy and verify an approved historic version by digest without writing a test object.

Under a fresh run prefix write two distinct payloads at the same key, recording both version IDs
and digests. Verify the current bytes, create a delete marker and paginate `ListObjectVersions`
(`ListBucketVersions` permission) to find both versions and the marker. Read the older payload by
ID (`GetObjectVersion`), compare bytes and digest, delete both versions and the marker by ID
(`DeleteObjectVersion`), then relist to exhaustion. Require zero versions and markers for the
entire run, including `PF-S3-01`. A missing current key is not proof. Check denial against an
out-of-scope synthetic control, never a live user object. On any failure attempt scoped cleanup,
retain the original error and report residual IDs for the storage owner; an incomplete listing
or cleanup fails the check. A trial without versioning runs current-object checks and reports the
historical steps as unavailable, not passed.

Preflight result: `passed`, `passed_with_waivers` or `failed`. A client failure stops before
Helm; a hook failure stops Helm before release workloads. Neither permits admission.

## 12.7 Postflight (in-cluster, after install)

Postflight runs as a Helm `post-install,post-upgrade` hook Job or as `kumoren postflight`. It
uses the hub's service account (the narrow Role of [ADR-0011](../adr/0011-install-helm-without-operator.md)),
because the checks must prove what the hub itself will be able to do. Probe objects carry the label
`kumoren.dev/probe=true` and are deleted at the end of the run, also on failure. For storage
checks the coordinator collects run-bound results from separately provisioned hub processes
using their own identities (§11.8); it cannot read or mount their credentials.

### 12.7.1 Checks

| Code | Check | Pass condition | Waivable |
|---|---|---|---|
| `PO-REL-01` | image digests | apply §16.5.3 including emergency revocation; each candidate image matches the signed manifest; retained serving pods match the previous signed set until cutover | no |
| `PO-SEC-01` | admission evidence | verify hook invocation, signed preflight and postflight envelope binding (§12.7.2); a copied run or altered config fails before promotion | no |
| `PO-DEP-01` | provisioned dependencies (including a strong private LiteLLM master key, generated for the bundle; no unsafe override) | all deferred checks in 12.6 run against generated settings before admission; report each result | no |
| `PO-DB-01` | schema version | `hub` and `oban` schemas in one database at the expected migration; a hub parameterized SQL change and `Oban.insert` in the §11.7 bridge transaction leave neither change on rollback and both on commit; reject `queue_db_split`; Hindsight migrations at the expected version | no |
| `PO-DB-02` | leadership | exactly one leader; epoch checked against the current leader; verify an increase on handoff, not before it; standby (HA) not Ready on the Runtime API Service; verify the §4.11.2 server idle limit and local dispatch lease, both effective transaction timeouts and watchdog enforcement (§11.7) | no |
| `PO-STOR-01` | probe PVC | a 1 GiB PVC with `storage.className` binds within 120 s; a probe pod writes, fsyncs and reads 256 MiB | no |
| `PO-RTC-01` | probe pod with RuntimeClass | for each non-empty `runtime.runtimeClassName` and `compute.runtimeClassName`, a probe pod starts and its sandbox self-test passes (for gVisor: the kernel version string identifies the sandbox) | no if set |
| `PO-NET-01` | NetworkPolicy enforcement | probe pods with agent and enabled job labels cannot reach the database, object store, hub admin port or internet directly; they can reach the egress proxy and permitted gateways | no |
| `PO-POD-01` | agent pod boundary | a probe agent pod passes the permission, loopback and credential checks plus read-only configuration, cache rebuild after deletion and refusal of team shell access and executable skills per [06-hermes-lifecycle.md#633-checks](06-hermes-lifecycle.md#633-checks) | no |
| `PO-OBJ-01` | hub transfer gate | agent and enabled job probes upload and read by scoped hub handle; verify digest, zero bytes on revoked or mismatched handles, no S3 secrets, redirects or direct/proxied S3 access | no |
| `PO-GW-01` | model gateway | attest the sole Gleam policy proxy and private transport digests; race two clients against one remaining shared allowance (§10); reject missing token, direct transport from runtime and failed reservation without dispatch; with an endpoint, a one-token test produces reservation and settlement rows | only the live completion if no endpoint exists; model traffic stays off until retest |
| `PO-GW-02` | MCP gateway | Ready; a call with an unknown scope is refused | no |
| `PO-KC-01` | bundled Keycloak | only with `idp.mode: keycloak`: realm imported, discovery reachable at the in-cluster and public URL, groups claim present in a test login | no if Keycloak is enabled |
| `PO-IDP-01` | `IdpStatus` health and status | `health()` passes and uncached `status(testPrincipal)` returns `active` with groups | yes (background disabled) |
| `PO-IDP-02` | `IdpStatus` disable test | 12.7.3 | only as specified in §12.7.2; never a confirmed false active |
| `PO-JOB-01` | compute executor | a probe job in the compute namespace runs, uploads an artifact, and its finish event is joined to a probe checkpoint exactly once | yes if `compute.enabled: false` |
| `PO-GPU-01` | GPU | with `compute.gpu.enabled`: a probe job sees the requested GPU | no if enabled |
| `PO-MM-01` | Mattermost loop | only with channels and sending enabled and the §15 gate open: post to the test channel by operation key and reconcile it; in `record` mode verify no transmission and require the live check at activation | no when sending |
| `PO-HEAD-01` | independent authority | on isolated test scope verify conditional append, rejected stale parent, authenticated current read and barrier, denial of rewind and role crossover; verify production binding read-only and §13 split prerequisites | no for protected traffic |
| `PO-BAK-01` | backup pipeline | for bundled CNPG require authenticated WAL upload and read-back via the independent hub backup and restore processes (no database S3 credential); WAL archiving produced a segment in `backup.target`; a base backup exists or is scheduled; replay journal object written | no for bundled CNPG or `production` |
| `PO-ALERT-01` | collector evidence (§14.7) | confirm fresh scrapes of WAL age, restore drill status and queue depth **and** job age for this candidate, including with external rules; see §12.9 for non-production Compose | no |
| `PO-OUT-01` | outbound silence | verify installer, node and workload observations against the profile from bootstrap through postflight; no undeclared attempts, even blocked ones, outside labelled negative probes | no |

For `PO-ALERT-01` and `PO-OUT-01`, the installer relays signed summaries from the company teams
(§11.13) via `kumoren-evidence` (A2b), mounted read-only by the postflight Job. Verify against
independently provisioned company trust anchors. Bind each summary to cluster, namespace,
release digest, current run ID and observation interval. Require actual collector samples
for the candidate after probe start, not a successful local `/metrics` GET or samples from the old
replica. Export explicit empty queue and never-run drill states; missing series are not zero.
Correlate DNS, direct, proxy and pull logs; allow only the exact expected denials of isolated test
probes. Missing, stale or incomplete coverage fails the check within `checks.timeoutSeconds`.
No extra cluster reads, monitoring write access or monitoring tokens in workload pods are needed.

### 12.7.2 Gate

The hub stores each run in `install_checks` (`run_id`, `phase`, `release_digest`, `started_at`,
`finished_at`, `result`, per-check rows with `code`, `status`, `detail`, `duration_ms`, `waiver`).
Kubernetes readiness means process and schema health, not user admission or leadership.
It never waits for a post hook. A separate serving selector excludes candidates from public
traffic; admin probes use an internal endpoint. A failed hook fails the release. A standalone
postflight must meet the same gate. On HA upgrades use the staged switch in chapter 13. It
admits users and enables agent wakes only when the latest postflight for the **running release
digest**, installation ID, generation and effective configuration with matching preflight has `result` `passed` or `passed_with_waivers`. Until then the web UI shows only the admin
install screen to platform admins and a maintenance page to others.

The installer (not the serving Role) conditionally patches the named public Service selector
from the recorded previous generation to the verified generation, then verifies endpoints
and admission; on upgrade use §13.3. Serialize promotions with rollback. Reject a stale
resourceVersion, a concurrent config change or mismatched endpoints: close candidate
admission and reconcile to the still eligible previous generation or maintenance. Test a
crash on either side of the patch; stale routes cannot bypass the hub check.

A waived disable test means `interactive_only`, not a successful probe. Refuse triggers, retries,
continuations and scheduled work; never waive a confirmed false active result.
Background work is gated separately: `background.enabled` becomes `true` only when `PO-IDP-01` and
`PO-IDP-02` pass ([05-identity-and-security.md#564-install-time-check-and-no-adapter](05-identity-and-security.md#564-install-time-check-and-no-adapter)).
A confirmed false active fails this generation outright. To recover interactive use select
`none` in a new configuration, explicitly waive the unavailable status checks and rerun
both phases. Missing or expired waivers close admission. This mode cannot pass a gate
requiring background work. An upgrade failure never promotes the candidate.

### 12.7.3 `IdpStatus` disable test

The `oidc_refresh` adapter is only correct if the IdP revokes refresh tokens when a user is
disabled. Some IdPs keep issuing tokens. The test proves the behaviour on the actual IdP:

Reject a human, operator or non-allowlisted `(iss, sub)` before mutation. Scope the separate
disable credential to this fixture only; never elevate the read-only status adapter.


1. For `oidc_refresh` obtain a fresh login and refresh token for `idp.status.testPrincipal` (stored in the vault like any
   user's). Other adapters use their dedicated test identity without requiring refresh.
2. Call uncached `status()`; the result must be `active`.
3. It disables the test account: with `disableTest.mode: admin_api` through the Keycloak admin API;
   with `manual` it shows "Disable the account `<sub>` in your IdP now" on the admin screen and in
   the CLI, and waits for explicit confirmation. Bound each of steps 3–5 separately by
   `disableTest.timeoutS`; require positive budgets and at least one poll interval per phase
   at preflight. Missing confirmation is `idp_disable_test_timeout`, not adapter failure.
   Test confirmation and detection either side of 600 and 900 s, absent confirmation and stuck active.
   The chart hook and SDK use one mandatory timeout of at least `3 × disableTest.timeoutS +
   checks.timeoutSeconds`; a manual confirmation at the bound must not hit the default 5-minute
   Helm hook. Test both paths at 900 s and one second before the overall deadline.
4. It polls uncached `status()` every 10 s up to `idp.status.disableTest.timeoutS`. Pass: `disabled` or
   `not_found` is returned. Fail: still `active` at the timeout → error
   `adapter_does_not_detect_disable`.
5. Persist a cleanup obligation **before** step 3. On success, error, interruption or timeout,
   restore the initially active dedicated test account (manual confirmation or test-only admin),
   discard revoked tokens and obtain a **fresh login** for `oidc_refresh`. Verify uncached
   `active` within the cleanup budget. Resume outstanding cleanup before a new run. Failure
   blocks promotion (`idp_disable_test_timeout`) and pages the identity owner; cleanup never
   clears the original failure. Record detection latency separately. Kill the Job after disable
   and verify recovery without reuse of the revoked token.

For `keycloak_admin` and `http_webhook` the same five steps run through those adapters. The test is
mandatory at install. On upgrade it is repeated when the adapter type, the issuer or the webhook
URL changed, or when the last pass is older than `disableTest.maxAgeDays`; otherwise the upgrade
runs `health()` and `status()` only.

## 12.8 One scenario for CLI and Helm

| Step | `kumoren install` | `helm upgrade --install` | Same because |
|---|---|---|---|
| 0. Cluster-admin step | `kumoren admin-step print` | same command or chart `README` | printed manifests are generated from the same values |
| 1. Values validation | schema check, local | Helm schema check | one `values.schema.json` |
| 2. Preflight | embedded client check, then chart hook | chart client check (12.6), then `pre-install`/`pre-upgrade` hook Job `kumoren-preflight` | same image digest, checks and report |
| 3. Release | `helm upgrade --install` through the Helm SDK in the hub image | Helm CLI | same chart |
| 4. Migrations | `kumoren-migrate` (expand only) | same chart: regular Job on first install waits for provisioned databases; on upgrade `pre-upgrade` hook after preflight | hub waits for schema before serving; postflight verifies completion |
| 5. Postflight | Job `kumoren-postflight` | `post-install`/`post-upgrade` hook Job | same image, same check list |
| 6. Readiness gate | CLI waits for the gate (12.7.2) and prints the report | `--wait` checks pod health before the post hook; Helm waits for hook completion; admission requires a passing report | the gate is in the hub |

If an operator runs `helm install --no-hooks`, steps 2 and 5 do not run, and the hub stays in
`awaiting_checks`. Recovery requires the installer to repeat the client check and run the chart
with hooks enabled. The admin API can repeat probes against a verified installation, never certify
installer rights or replace a missing hook result.

Exit codes of the CLI: `0` passed, `10` passed with waivers, `20` preflight failed, `30` Helm
failed, `40` postflight failed, `50` timeout. The report is printed as a table and written as JSON
(`--report report.json`) with the same structure as the admin API.

## 12.9 Compose profiles (single node)

`kumoren up --profile <name>` renders `compose.yaml` from the same values schema (keys that make no
sense on one host are rejected) and runs `docker compose` with it.

| Profile | Services | IdP | Purpose |
|---|---|---|---|
| `trial` | all-in-one image: hub, PostgreSQL, filesystem object store, gateways, egress proxy | local accounts allowed, or Keycloak | look at the product in minutes; not for real data |
| `dev` | hub (source mount, code reload), PostgreSQL, SeaweedFS, model gateway, MCP gateway, egress proxy, Keycloak with a seeded realm (two teams, admin, steward, two members), Mailpit-style local sinks are **not** included; outbound adapters run in `record` mode | bundled Keycloak | development of the Gleam hub and Kumoren Engine; the integration test suite |
| `single-node` | hub, PostgreSQL, SeaweedFS or filesystem, gateways, egress proxy, optional Keycloak | company OIDC by default | small production install |

Rules of the `dev` profile:

- No model endpoint is preconfigured; there is no default model. The developer registers an
  endpoint. The test suite registers a fake OpenAI-compatible endpoint (own, no reference) that
  replays recorded responses; the fake is only in the `test` override file and never in a release
  image.
- Outbound adapters (Mattermost, MCP connections with write tools) run in `record` mode: requests
  are written to a local table and never sent. This is the same mode the restore drill uses
  ([13-operations-and-recovery.md#139-isolated-restore-drill](13-operations-and-recovery.md#139-isolated-restore-drill)).
- The `local` executor uses rootless Podman; the hub container never mounts the Docker or Podman
  socket.
- Preflight and postflight run in Compose too (`kumoren up` calls them); probe PVC and RuntimeClass
  checks are replaced by a volume write test and an optional `runsc` probe container.

Apply the same gates to every Compose profile. For local execution, use an isolated host runner
with a mutually authenticated local API. Bind each request to job, attempt, approved image
and limits (§10); reject replay, untrusted peers, host mounts and socket forwarding.
Repeat PO-NET-01 and PO-OBJ-01 including host routes, direct transport and proxy bypass;
if isolation or revocation cannot be enforced, disable execution.

In Compose use host-level deny rules and read-only files instead of NetworkPolicy and ConfigMap
for egress evidence. For production require the same collector evidence as on Kubernetes, bound
to the host and Compose project. Disposable `trial` and `dev` runs without monitoring must show
`PO-ALERT-01` as `not_applicable` with the reason and cannot certify a company deployment.

## 12.10 Offline and air-gapped install

The [§16.3 matrix](16-acceptance-and-release.md#163-independent-install-scenarios) governs
acceptance. For **standard** run IS-01 online and IS-02/03 using the signed release chart,
installer and check client, pinned images, manifest, signatures, SBOMs, provenance, notices,
compatibility matrix and operator guides. No air-gap archive is required. If **offline** is
claimed, repeat IS-01 from local media and IS-02/03 inside the boundary, and require IS-04.
Never substitute one profile's results for the other. Both enforce §11.9. An online mirror
alone does not select `offline`. The rest of this section applies only to that additional profile.

### 12.10.1 Bundle

`kumoren bundle --version <release> --out kumoren-<release>.tar` (run where the internet is
available) produces one archive:

| Content | Form |
|---|---|
| Standard release materials, including installer, check client, guides, compatibility matrix, signed attestations, licences and NOTICE | local copies, pinned by the signed bundle manifest; include verification tools and public key (trust its fingerprint independently) |
| Umbrella chart and subcharts | `.tgz` with digests |
| Every image of the release, including optional ones (Keycloak, CloudNativePG `Cluster` images, SeaweedFS, egress proxy, probe images) | OCI image layout, referenced by digest |
| Embedding model weights and reranker model | files with SHA-256 and licence recorded in the release manifest |
| Tokenizer and other caches used by Kumoren Engine and the model gateway at start | files baked into images; environment set to offline mode (`HF_HUB_OFFLINE=1` and equivalents) |
| Release manifest | versions, digests, licences, SBOM per image |
| Signatures | detached signatures of the manifest and images |
| Default realm export for bundled Keycloak | JSON |

### 12.10.2 Procedure

1. Transfer the archive; apply §16.5.3 current independent revocation evidence before trusting the signature (`kumoren bundle verify`).
2. `kumoren bundle push --registry registry.example.internal/kumoren` copies images by digest into
   the company registry.
3. Set `delivery.profile: offline`, `global.imageRegistry`, `global.imagePullSecrets` and `global.caBundle.configMap`.
4. Run the normal scenario (12.8). `PF-OFF-01` verifies that every digest is present and that no
   value points at a public registry or public endpoint.
5. Postflight `PO-OUT-01` verifies that no component attempted to reach a host outside the
   allow-list during the run.

### 12.10.3 Rules

- No component downloads anything at start or run time: no model weights, no plugins, no skill
  packages from public indexes, no schema files. Skills and MCP servers come from the registry in
  the hub ([09-registry-skills-mcp.md](09-registry-skills-mcp.md)).
- Job images used by teams must also be mirrored; the compute plane accepts image references only
  from allowed registries (`compute.allowedRegistries`, default `[global.imageRegistry]`).
- The company CA is added to the trust store of every component, of agent pods and of job pods.
- Upgrades use a new bundle; the offline profile never contacts the release feed.

## 12.11 Install error catalogue

Every failed check produces one code from this table. The admin screen, the CLI report and the
admin API use the same codes and texts. Codes are stable across releases; a new code is additive.

| Code | Check | Cause | Fix |
|---|---|---|---|
| `k8s_version_unsupported` | `PF-K8S-01` | cluster older than the supported window | upgrade the cluster or use an older Kumoren release |
| `namespace_missing` | `PF-K8S-02` | cluster-admin step A1 not done | run `kumoren admin-step print`, give it to the cluster admin |
| `installer_rights_insufficient` | `PF-K8S-03` | RoleBinding of A2 missing or too narrow; report lists missing verbs | cluster admin applies the printed RoleBinding |
| `quota_insufficient` | `PF-K8S-04` | quota below the preset | raise quota (A3) or choose a smaller preset |
| `values_invalid` | `PF-VAL-01` | schema error, missing required key, secret in plain values | fix values; move secrets to `Secret` objects |
| `retention_unset` | `PF-VAL-01` | `backup.retention` or `audit.retention` missing or zero | set the retention the company decided |
| `secret_missing` | `PF-SEC-01` | referenced Secret or key absent or empty | create the Secret |
| `dns_unresolved` | `PF-DNS-01` | host name does not resolve from the namespace | fix DNS or the value; check the cluster DNS forwarders |
| `tls_untrusted` | `PF-CA-01` | certificate chain not trusted; report names host and issuer | add the issuing CA to `global.caBundle.configMap` |
| `idp_discovery_failed` | `PF-IDP-01` | issuer unreachable, wrong URL, issuer mismatch, missing grant types | correct `idp.issuer`; enable authorization code and refresh grants for the client |
| `idp_client_rejected` | `PF-IDP-02` | wrong client id or secret, redirect URI not registered | register `https://<hub.host>/auth/callback`, rotate the secret into the Secret |
| `idp_groups_claim_missing` | `PF-IDP-03` | token has no groups claim or no admin group | add a groups mapper to the client; put the admin in `idp.adminGroup` |
| `idp_status_unreachable` | `PF-IDP-04`, `PO-IDP-01` | adapter cannot reach IdP or bridge | open egress to the IdP; check webhook certificate; background stays disabled until fixed |
| `adapter_does_not_detect_disable` | `PO-IDP-02` | the IdP kept the refresh token of a disabled user valid, or the webhook kept returning `active` | switch to `keycloak_admin` or `http_webhook`, or change the IdP's token revocation setting; rerun postflight. Background stays disabled; recover interactive use via §12.7.2 |
| `idp_disable_test_timeout` | `PO-IDP-02` | test confirmation or account cleanup exceeded its budget | complete cleanup and rerun from active; increase `disableTest.timeoutS` |
| `db_unreachable` | `PF-DB-01` | network, TLS or credentials | fix URL, Secret or firewall; PostgreSQL 16+ |
| `db_extension_missing` | `PF-DB-02` | `pgvector` or required functions missing | ask the DBA to install the extension in the Hindsight database |
| `db_role_invalid` | `PF-DB-03`, `PO-DB-01` | ownership, audit rights or role separation violates §11.7 | separate owner, migration and serving credentials; repeat privilege probes |
| `db_direct_url_required` | `PF-DB-04` | `database.url` is a transaction-mode pooler and `directUrl` is missing | set `database.directUrl` to the primary, bypassing the pooler |
| `db_session_not_stable` | `PF-DB-04` | advisory lock lost between transactions or `NOTIFY` not received on the direct URL | the direct URL still goes through a pooler or a proxy that recycles sessions; point it at the primary |
| `hindsight_db_shared` | `PF-DB-05` | Hindsight URL names the hub database | create a separate database |
| `cnpg_operator_missing` | `PF-DB-06` | CloudNativePG API not served, or dry run forbidden | cluster admin installs operator and CRDs and grants the namespace verbs (A6), or use `database.mode: external` |
| `db_pitr_unconfirmed` | `PF-DB-07` | WAL archiving off on an external database | enable PITR on the database or attach current company restore evidence |
| `s3_access_denied` | `PF-S3-01…03`, `PO-DEP-01` | denied operation or invalid role scope; report role, bucket, redacted prefix, exact action (including version list/read/delete), step and request ID | correct only that policy under 11.8; rerun, never grant bucket-wide access |
| `s3_versioning_off` | `PF-S3-02` | versioning disabled or suspended | enable versioning before pilot or production |
| `s3_version_probe_failed` | `PF-S3-01…02` | missing or reused ID, digest mismatch, incomplete list, failed abort or residual version/marker | inspect failed step and run IDs; clean only that prefix and repeat |
| `s3_hub_unreachable` | `PF-S3-03` | DNS, TLS or signed request fails | fix hub endpoint, CA, path style or signing region; never open pod access |
| `object_gate_failed` | `PO-OBJ-01` | transfer digest or isolation violation | keep admission closed; check hub grants, proxy and NetworkPolicy |
| `kms_unavailable` | `PF-KMS-01` | KMS endpoint unreachable or wrap/unwrap denied | grant the hub identity wrap and unwrap on `vault.kms.keyId` |
| `model_endpoint_unusable` | `PF-MOD-01`, `PO-GW-01` | endpoint unreachable, or lacks tool calling or streaming | fix the endpoint; incompatible models stay visible with their limitation, never silently replaced |
| `mcp_gateway_unavailable` | `PO-GW-02` | MCP gateway not Ready or an unknown scope was accepted | keep admission closed; fix gateway readiness and scope policy; reject the call |
| `gpu_probe_failed` | `PO-GPU-01` | `compute.gpu.enabled` but the probe job sees no requested GPU | fix the device plugin, RuntimeClass or node pool; no GPU jobs until the probe passes |
| `attestation_invalid` | `PF-SEC-01`, `PO-SEC-01` | hook trigger, image identity or attestation does not match the running release and configuration hash | rerun the applicable check; never accept an inherited or unsigned report |
| `mattermost_unreachable` | `PF-MM-01`, `PO-MM-01` | bad token, unsupported server, WebSocket blocked | fix token or proxy; channels stay off |
| `offline_image_missing` | `PF-OFF-01` | a digest is missing in the company registry | rerun `kumoren bundle push` |
| `alert_scrape_unverified` | `PO-ALERT-01` | missing or invalid collector evidence | check N5 and candidate labels, repair scrape and repeat postflight |
| `upgrade_path_invalid` | `PF-UPG-01` | skipping a release with a contract migration, unsafe automatic rollback or unsupported downgrade | use the supported path and §13.4.1 barrier |
| `image_digest_mismatch` | `PO-REL-01` | a pod runs an image other than the release manifest | check registry mirroring and admission mutations; redeploy |
| `migration_incomplete` | `PO-DB-01` | migration Job failed or still running | inspect Job logs; migrations are re-runnable |
| `leadership_invalid` | `PO-DB-02` | no leader, or two replicas Ready for the Runtime API | check direct URL; see the runbook "Hub leader flapping" in [chapter 13](13-operations-and-recovery.md#1311-incident-runbooks) |
| `storage_class_unusable` | `PO-STOR-01` | probe PVC did not bind or I/O failed | pass the correct `storage.className`; ask the cluster admin |
| `runtime_class_unusable` | `PO-RTC-01` | probe pod with the RuntimeClass failed to start or the sandbox test failed | pass an existing RuntimeClass name or leave it empty |
| `network_policy_not_enforced` | `PO-NET-01` | probe agent pod reached a forbidden destination | use a CNI that enforces NetworkPolicy |
| `agent_boundary_violation` | `PO-POD-01` | a permission, loopback or credential check of chapter 6 failed | do not enable agents; report a defect; check that no admission webhook alters pod specs |
| `keycloak_not_ready` | `PO-KC-01` | bundled Keycloak did not import the realm or is unreachable | inspect Keycloak logs; check its database |
| `compute_probe_failed` | `PO-JOB-01` | probe job did not run, upload or join | check compute namespace Role and quota |
| `recovery_proof_missing` | `PO-HEAD-01` | missing or stale head, unsafe identity or unsupported split | keep admission closed; repair independent authority or topology and repeat |
| `backup_pipeline_inactive` | `PO-BAK-01` | no WAL segment or journal object in `backup.target` | fix backup credentials and target |
| `outbound_traffic_detected` | `PO-OUT-01` | a component tried to reach a host outside the allow-list | treat as a defect; block and report the component |
| `checks_timeout` | any | run exceeded `checks.timeoutSeconds` | the report names the slow check; rerun |

## 12.12 Screen 20: install and settings

![Install and settings](mockups/20-admin-install.png)

**Role.** Platform admin (`platform.manage`). Team admins, members and auditors cannot open it.

**What it shows.** The last preflight run (external checks: IdP discovery, DNS, S3, PostgreSQL,
model endpoints, CA bundle) and the last postflight run (probe PVC on the named StorageClass, probe
pod with the named RuntimeClass, bundled Keycloak or "not_applicable — company IdP in use"), each with
result, detail and the fix hint from the error catalogue. Dependency readiness of hub replicas,
gateways, MCP hub, Oban queues and object store. Key settings with their source (`values.yaml` or
chart default), including `backup.retention`, backup schedule, session limits, telemetry and update
checks, and the running runtime image. The backup drill block shows the last test restore with
measured RPO and RTO, what was restored and verified, and the isolation target.

**Actions.** Run preflight and postflight; open a failed check with its fix; download the check
report; run a test restore; download the drill report. Settings are read-only on this screen: they
change through values and an upgrade, so that the cluster state and the values file never diverge.

**API calls.**
- `GET /api/v1/admin/checks?phase=preflight|postflight&release=current` — last runs and their rows;
- `POST /api/v1/admin/checks:run` (`phases`, `Idempotency-Key`) → `202` with `run_id`;
- `GET /api/v1/admin/checks/{run_id}` — progress and results;
- `GET /api/v1/admin/checks/{run_id}/report` — JSON report identical to the CLI `--report`;
- `GET /api/v1/admin/dependencies` — readiness of components;
- `GET /api/v1/admin/settings` — effective settings with sources, secrets masked;
- `POST /api/v1/admin/restore-drills` (`Idempotency-Key`) → `202` with `drill_id`;
- `GET /api/v1/admin/restore-drills/{drill_id}` and `GET /api/v1/admin/restore-drills/{drill_id}/report`.

**States.**
- **Loading:** "Running postflight probes against the namespace…" with a per-check progress list.
- **Empty:** "Install not started — run preflight to see checks."
- **Error:** a failed check is shown with its code and fix, for example `tls_untrusted` "CA bundle
  check failed; install paused before creating any pod". The gate stays closed.
- **Denied:** `403 forbidden` when the user lacks `platform.manage`. The screen never asks for
  cluster-admin rights; cluster-scoped work is the printed admin step (12.4).
- **Recovery:** after the operator fixes the cause and reruns, the run resumes from the same
  scenario step; the earlier failed run stays in history.

## 12.13 Upgrade checks

Upgrade runs the same scenario as install (12.8) with `pre-upgrade` and `post-upgrade` hooks. In
addition:

- preflight `PF-UPG-01` checks the upgrade path and signed §18 compatibility matrix. Verify
  pinned contract digests, mixed R/R−1 consumers and feature fallback, and retain the signed
  rollback set locally for offline installs; reject unsupported combinations before migration;
- every preflight check is repeated, because the company's IdP, CA, DNS, S3 or database may have
  changed since the last install;
- postflight repeats every in-cluster probe, including the probe PVC and RuntimeClass probes,
  because a node pool or StorageClass change is a common source of broken wakes;
- the `IdpStatus` disable test follows the rule in 12.7.3;
- the gate (12.7.2) is evaluated per release digest, so users stay on the previous hub replica
  during a rolling upgrade until the new one has passed postflight
  ([13-operations-and-recovery.md#133-upgrade](13-operations-and-recovery.md#133-upgrade)).

## 12.14 Test on a clean namespace without cluster-admin

This test is part of the release criteria of [chapter 16](16-acceptance-and-release.md).

1. A cluster admin runs only the applicable printed steps, including A2b and A7.
2. An independent operator with only the namespace `admin` RoleBinding installs `standard` from
   declared online sources with external PostgreSQL and S3, company OIDC and `oidc_refresh`.
   Repeat from local media in a fresh namespace if `offline` is claimed.
3. Expected: preflight passes; Helm creates no cluster-scoped object (verified by audit log of the
   API server: no request by the installer identity outside its namespaces returns a create);
   postflight passes, including the probe PVC and probe pod; the disable test passes; the hub
   admits the first user.
4. The same run with the chart client check followed by `helm upgrade --install` instead of `kumoren install` produces a report with
   the same check codes and results.
5. Negative variants: CloudNativePG selected without the operator → `cnpg_operator_missing` before
   any object is created; wrong StorageClass name → `storage_class_unusable`, agents not enabled;
   IdP that keeps refresh tokens after disable → `adapter_does_not_detect_disable`, background
   disabled, candidate blocked until §12.7.2 recovery; `database.url` at a pooler without `directUrl` →
   `db_direct_url_required`.

## 12.15 Acceptance

1. The chart contains no CRD, ClusterRole, ClusterRoleBinding, StorageClass, RuntimeClass,
   PriorityClass or webhook configuration (chart lint test).
2. On a clean namespace with only the namespace `admin` RoleBinding, `kumoren install` completes and
   the hub admits a user (12.14).
3. `kumoren install` and `helm upgrade --install` on identical values produce reports with identical
   check codes, order and decisions on fixed fixtures, excluding timestamps, durations and run IDs.
4. `helm install --no-hooks` leaves the hub in `awaiting_checks`; no user can sign in and no agent
   wakes until the installer repeats the client check and Helm with hooks enabled; the admin API alone cannot unlock it.
5. With `idp.mode: oidc` (default) no Keycloak pod, Secret or database exists.
6. Repeat in a clean namespace as the same installer after A1–A8 with CNPG, SeaweedFS and
   Keycloak. No external DSNs or early requests to bundled services. Require PO-DEP-01,
   PO-DB-01 and PO-KC-01 before admission. Break each generated endpoint in turn: admission
   stays closed. Split the queue database: `queue_db_split` in either deployment mode.
7. A wrong `storage.className` fails `PO-STOR-01`; a wrong `runtime.runtimeClassName` fails
   `PO-RTC-01`; neither is detected by reading cluster-scoped objects.
8. An IdP that does not revoke refresh tokens on disable produces `adapter_does_not_detect_disable`
   and a failed gate; prove interactive-only recovery and denied background starts per §12.7.2.
9. Missing `backup.retention` fails preflight with `retention_unset`.
10. Both profiles fail on an undeclared direct or proxied attempt, even if blocked. `standard`
    passes without the archive. For `offline`, remove a mirrored image, then separately introduce
    a public lookup: fail each run without online fallback; pass with complete local inputs only.
11. Each code in 12.11 is produced by at least one automated negative test.
12. Upgrade from R−1 repeats every applicable preflight and postflight check, and the report
    lists each as run, not applicable or waived with its signed reason and expiry.
13. The admin screen shows the same codes and fixes as the CLI report.
14. On external and bundled stores independently deny each action in 11.8. Require a named
    role/action failure, no admission, no live data access by probes and a clean rerun after repair.
15. With `alerts.enabled: true`, remove each required series separately; repeat with external
    rules and with only the previous release scraped. `PO-ALERT-01` blocks admission despite
    healthy pods. Restore current samples and rerun successfully through CLI and Helm.

## 12.16 Decision records

- [ADR-0032: Install checks split, OIDC default](../adr/0032-install-checks-split-oidc-default.md) — created by this chapter; closes B12.
- [ADR-0011: Install: Helm chart and in-hub reconcile, no CRD operator](../adr/0011-install-helm-without-operator.md) — namespace-scoped Role, no CRDs.
- [ADR-0003: Two deployment modes](../adr/0003-two-deployment-modes.md) — cluster and single-node from one code base.
- [ADR-0022: Background start check and revocation](../adr/0022-background-start-check-and-revocation.md) — `IdpStatus` adapter and its install check.
- [ADR-0026: Hub leadership, sessions, epoch](../adr/0026-hub-leadership-sessions-epoch.md) — direct database endpoint.
- [ADR-0025: Terminal file boundary](../adr/0025-terminal-file-boundary.md) — postflight probe agent pod checks.
- [ADR-0029: Backup and restore topology](../adr/0029-backup-and-restore-topology.md) — separate Hindsight database, versioned bucket, `backup.retention`.
- [ADR-0021: Fully open source](../adr/0021-fully-open-source.md) — no telemetry by default.
