# 11. Company infrastructure

Company prerequisites and owners (B12). Checks: [chapter 12](12-installation.md#126-preflight-external-before-install).

## 11.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table); adopted: Kubernetes NetworkPolicy, RBAC (`Role`, `RoleBinding`, `SelfSubjectRulesReview`), `ResourceQuota`. Company infrastructure is zone Z7; upstreams Z6.

## 11.2 Principles

Only §11.3 paths exist; nothing dials into agent or job pods; only the hub uses application databases; TLS verification is never off (§11.5); rights are namespace-scoped, class names come from values (§11.10); every prerequisite has one accountable owner (§11.12, §11.13).

## 11.3 Ports and permissions matrix

Ports are chart defaults, changeable in values; NetworkPolicies are generated from the same values. Row: `ID source → destination: port, protocol; purpose`; 443 means HTTPS. Single-node (Compose): the company opens only `*` rows.

Opened by (outside the namespace; "chart" = chart NetworkPolicy): chart — I-rows (I12: chart or database team), N5–N7, O8, O12; network team — N1–N4, O1, O4, O6, O6a, U1–U5; also cluster — N1 (ingress), O12, O13, U7; messenger admin — N3 (registers URL), U3; monitoring — N5, O10; identity — N7, O4, O5; database — O1 (`pg_hba`), O2, O3; security — O6a, O9, O11; storage — O6; endpoint owner — U1; tool owners — U2; team admins — U4 (lists); registry owner — U6, U7.

### 11.3.1 Inbound to the Kumoren namespace

- N1* browsers (Z0) → ingress → hub `web`: 443→8080 (HTTP/1.1 or 2); UI assets, unbuffered SSE, `/api/v1`, `/auth/callback`.
- N2* MCP clients, scripts → same; API tokens, MCP. N3* Mattermost → same; `/hooks/mattermost/*`. N4* company webhook senders → same; `/hooks/tasks/*`, signed per trigger.
- N5 company monitoring → hub, gateways, egress proxy: 9090, HTTP; `/metrics`, no data or secrets.
- N6 kubelet → every pod: probe ports, HTTP or `exec` (`agent`: `exec` only).
- N7 browsers → bundled Keycloak via own ingress: 443→8443.
- No inbound path to agent or job pods; no external path to Runtime API, gateways or Hindsight.

### 11.3.2 Inside the Kumoren namespaces

- I1 agent pod (`agent`, Z3) → hub `runtime` (leader): 8443, HTTP/2, NDJSON; Runtime API v1 ([§4.5](04-planes-and-contracts.md#45-runtime-api-v1)).
- I2 agent pod → model gateway: 4000, OpenAI-compatible, SSE; turn token. I3 → MCP gateway: 8090, MCP Streamable HTTP; turn token.
- I4 agent and job pods → egress proxy: 4750, `CONNECT` over mTLS (TLS end to end); all other outbound HTTPS.
- I5–I7 model gateway, MCP gateway, egress proxy → hub `internal`: 8444, mTLS; respectively reservation, settlement, usage, audit, endpoint registry; per-call grants, decisions, audit; allow-list per pod identity, denial audit.
- I8 hub → Hindsight: 8888, HTTP, mTLS when `hindsight.tls.enabled`; only the hub calls Hindsight.
- I9 hub → hub pods: 8444, mTLS; leader forwarding; no Erlang distribution in v1 ([ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md)).
- I10 job pod (`kumoren-compute`, Z5) → hub `runtime`: 8443; transfers, heartbeat, finish report with the job grant (cross-namespace). I11 job pod → model gateway: 4000; only with a model grant in the spec.
- I12 bundled Keycloak → its database: 5432, PostgreSQL over TLS. I13 hub and identity probes → bundled Keycloak: 8443, issuer validated; the disable test uses a separate test-only identity.
- HTTPS everywhere unless noted. `web`, `runtime`, `internal` are separate ports; agents are denied `web` admin and `internal` (`PO-NET-01`).

### 11.3.3 Outbound from the Kumoren namespaces to company infrastructure (Z7)

- O1* hub → PostgreSQL primary (pooler or direct): 5432 (pooler often 6432), TLS required. O2* hub → PostgreSQL **direct**: 5432, TLS; leadership and `LISTEN`, never a transaction pooler ([§4.11.1](04-planes-and-contracts.md#4111-connection-classes)). O3* Hindsight → its database: 5432, TLS.
- O4* hub → OIDC IdP: 443; login, refresh, `IdpStatus` (`oidc_refresh`). O5 hub → IdP admin API or status bridge: 443 (mTLS for `http_webhook`).
- O6a hub admission, restriction writer, recovery identities → independent deny authority (§13.6.6): 443, mutual TLS; writer appends conditionally, restore verifies read-only; no rewind or deletion.
- O6* hub → S3: 443. O7 agent and job pods → S3: denied; use I1 or I10. O8 bundled CloudNativePG backup and recovery clients → isolated hub backup listener: 8444, mTLS; only the hub backup process reaches S3 (O6).
- O9 hub → KMS plugin: 443 or plugin port, mTLS where supported; wrap/unwrap only.
- O10 hub, gateways, Hindsight → OTLP collector: 4317 (gRPC) or 4318 (HTTP), TLS; only if `telemetry.otlp.endpoint` set. O11 hub → SIEM or log collector: HTTPS or syslog over TLS.
- O12 every pod → cluster DNS: 53 UDP and TCP; no object-storage exception.
- O13 hub → Kubernetes API: 443 or 6443; namespaced objects in the two namespaces only (§11.10).

### 11.3.4 Outbound to upstreams (Z6)

- U1* model gateway → each registered endpoint: 443 or URL port; provider keys only here. U2* MCP gateway → remote MCP servers, tool APIs: 443.
- U3* hub → Mattermost: 443, WebSocket. U4* egress proxy → allow-listed hosts: 443 via `CONNECT`. U5 egress proxy → company upstream proxy: per proxy, HTTP `CONNECT`.
- U6 hub → image registry: 443; digest checks only. U7 kubelet of agent and compute nodes → image registry: 443; image pulls.

### 11.3.5 Paths that must be refused

From agent and job pods, direct or proxied: object store incl. virtual-host aliases (`PO-NET-01`, `PO-OBJ-01`); PostgreSQL, any port (refused or timeout); any model endpoint directly (tested with the first registered one); hub `web` admin and `internal`; unlisted hosts (direct refused by NetworkPolicy; via proxy `403`, audited, `PO-OUT-01`) — all `PO-NET-01`. Also refused: agent pod → another agent pod (`PO-NET-01`); `terminal` → Kubernetes API, no token (`PO-POD-01`); any pod → project domains such as telemetry or update checks (`PO-OUT-01`).

## 11.4 DNS

- Company resolves `hub.host` to the ingress, and in-namespace the IdP issuer, PostgreSQL pooler and direct, object store, KMS, model endpoints, Mattermost, allow-listed hosts. No own zone needed.
- Virtual-host S3 (`<bucket>.<endpoint>`) needs a wildcard record, else `objectStore.pathStyle: true`; DNS, TLS and signing are verified from the hub and its preflight (`PF-S3-03`), never from agent or job pods.
- `PF-DNS-01` resolves inside the namespace and names the failing host.
- The proxy refuses private resolved addresses outside `egress.internalHosts`. Gateways respect TTLs.

## 11.5 TLS and the CA bundle

- ConfigMap `global.caBundle.configMap`, key `ca.crt` (PEM roots and intermediates); security owns content, operator installs. Added to, never replacing, the system store.
- Consumers: hub (HTTP clients; Postgrex `sslmode=verify-full`); model gateway `SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE`; MCP gateway and proxy at the default path; Hindsight `sslrootcert`; agent and job pods mount `/etc/ssl/certs/ca-certificates.crt` read-only with `SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE`, `NODE_EXTRA_CA_CERTS`, `GIT_SSL_CAINFO`. The hub copies it to the compute namespace with a content hash label.
- No `insecureSkipVerify` or unverified `sslmode=require`; plaintext only via `allow_plaintext` (warning).
- A TLS-intercepting U5 works only with its CA in the bundle. The proxy never intercepts TLS; it filters on `CONNECT` host and SNI.
- Rotation: new root added before any switch, old removed after; bundle hash enters the pod template by explicit upgrade, digest verified on every replacement, stale agents and jobs recreated. Editing the ConfigMap alone is a failed rotation.
- `PF-CA-01` names failing host and missing issuer.
- Ingress certificate `ingress.tls.secretName` from the company or cert-manager; no ACME client.

## 11.6 Identity provider (OIDC)

- Company IdP by default ([ADR-0032](../adr/0032-install-checks-split-oidc-default.md)), else bundled Keycloak. No LDAP bind, SCIM or IdP write access; users created at first login.
- Confidential client, code flow + PKCE, exact redirect `https://<hub.host>/auth/callback`, post-logout `https://<hub.host>/`, scopes `openid profile email groups offline_access`.
- Groups claim (default `groups`) in ID token or userinfo, nested groups flattened; groups `idp.adminGroup`, `idp.auditorGroup`, team groups; test principal `idp.status.testPrincipal`.
- Access tokens 5–15 min; refresh every `session.refreshMinutes` (15); disabling an account revokes its refresh tokens.
- `IdpStatus` adapter ([§5.6](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check)): `oidc_refresh`, `keycloak_admin`, `http_webhook` (mTLS) or `none` (background disabled).

## 11.7 PostgreSQL

- Hub database (schemas `hub`, `oban`), owner `kumoren_owner` NOLOGIN, assumed only by the isolated migration Job. Serving `kumoren_hub`: no ownership or owner membership, DDL, BYPASSRLS or grant option; audit INSERT and scoped SELECT only. Migration credentials never in serving pod templates.
- Hindsight `kumoren_memory` in another database (`PF-DB-05`); Keycloak `kumoren_keycloak` only with `idp.mode: keycloak`.
- `PO-DB-01`, after every migration, checks effective inherited and PUBLIC privileges: as runtime, SET ROLE to owner, self-grant, UPDATE, DELETE, TRUNCATE and audit trigger removal all fail (`db_role_invalid`, [§12](12-installation.md)).
- PostgreSQL 16+, `sslmode=verify-full`, `pgvector` (Hindsight), `pgcrypto` (hub) (`PF-DB-02`), PITR (`PF-DB-07`), synchronous HA ([ADR-0029](../adr/0029-backup-and-restore-topology.md)); connections sized per §14.3.6 (reject a shared HA server sized only for the hub).
- Leadership and `LISTEN` use a direct endpoint; a pooler fronts only `database.url`, never `database.directUrl` (`PF-DB-04`).
- Every mutation path has nonzero `statement_timeout` and `idle_in_transaction_session_timeout`, incl. `SET LOCAL` in pooled transactions. An independent watchdog, without superuser, terminates verified Hub backends (backend and transaction identity, not PID) on reserved connections. Without enforcement fenced writes block; the fence is never bypassed for the 30 s dispatch target.
- One `Repo.transaction` per change (SQL, outbox, `Oban.insert`, no network I/O): [§18.3.2](18-repositories.md#1832-kumoren-hub--control-plane).
- Bundled CloudNativePG needs operator and CRDs (A6); the chart holds `Cluster`, `Backup`, `ScheduledBackup` in the namespace only; O8 ends at the hub backup process, which accepts only authenticated cluster-bound streams.

## 11.8 Object storage

- Prefixes `snapshots/`, `jobs/<job_id>/`, `inputs/`, `uploads/`, `skills/`, `knowledge/`; `backup.target/` (default `backup/`); `backup.target/journal/` append-only, never the current head; `kumoren-preflight/<run>/` cleaned by version ID.
- Only the hub (incl. its probe, backup, recovery, erasure processes) talks to S3. A handle covers one exact object and one method for 15 min within the job deadline, is bound to principal, purpose and version for `job:<job_id>`, and is rechecked before each GET, range and retry. Callers get no credentials, redirects or pre-signed URLs and never list or delete.
- The hub limits uploads, verifies digests, aborts incomplete multipart writes, rejects outputs above the single-PUT limit when multipart is unavailable.
- Identities and maximum permissions:
  - Serving: `GetObject`, `PutObject`, `DeleteObject`, `AbortMultipartUpload`, `ListBucket` on data prefixes, not backup or probes; delete only marks.
  - Backup writer: `PutObject`, `AbortMultipartUpload`; fresh keys under `backup.target`; no overwrite, read, delete.
  - Restore: `ListBucketVersions`, `GetObjectVersion`; approved source prefixes and backup set; read-only. Restores write as the destination hub identity.
  - Purge: `ListBucketVersions`, `DeleteObjectVersion`; exact target keys, never backup, journal or other tenants; no read. Drills purge an isolated copy.
  - Probe: `GetBucketVersioning` per bucket; all other actions above only under a unique probe prefix; proves no other role.
- Maintenance credentials are never mounted in or readable by the serving hub; each run is audited, its credentials expire. Production policies pass a separate scope check.
- Versioning required for production and pilot (`PF-S3-02`); only a disposable trial may warn, never claiming historical recovery or verified purge.
- Storage team's lifecycle expires non-current versions after `backup.retention`; Kumoren only reports a mismatch. Object lock retention ≥ `backup.retention`.
- O6 only from hub workloads; the store is never in proxy allow-lists (`PO-OBJ-01`).

## 11.9 Egress

- Smokescreen; per-pod mTLS client certificates from the chart CA, valid for the wake or job.
- Loopback CONNECT listener via a supervised tunnel; identity mounted for the tunnel only, never in the shell; policy bound to the authenticated pod, never a forwarded header.
- `PO-NET-01`: a permitted connection succeeds; plaintext on I4, missing or expired certificates, spoofed roles are rejected; no fallback when tunnel or policy lookup fails, incl. via U5.
- Lists only narrow: `egress.allowList` → team subsets → job `egress` ([§10](10-models-and-compute.md)). Outside: `403` plus audit row (agent, job, host, time). No learning mode.
- Network team allows 443 from proxy source addresses to listed hosts or U5, and from gateways to endpoints and tools; source addresses stable via egress nodes or CNI egress gateway.
- Delivery profiles ([§12.10](12-installation.md)) deny undeclared egress incl. DNS, direct, proxies, node pulls; `standard` declares release sources for installer and node pulls only; `offline` keeps everything internal. Flow and denial records feed `PO-OUT-01`.

## 11.10 Kubernetes RBAC

- installer: `admin` ClusterRole by RoleBinding in `kumoren`, `kumoren-compute` (A2; CNPG verbs A6).
- `kumoren-preflight` (release namespace, A2b): get named probe Secrets and CA ConfigMap; get/patch own report.
- `kumoren-hub` in `kumoren`: create, get, list, watch, delete `pods`, `persistentvolumeclaims`, `configmaps`, `services`, `events`; get `pods/log`. In `kumoren-compute`: same verbs on `jobs.batch`, `pods`, `configmaps`; get `pods/log`; `secrets` create only — with owner-reference cleanup, type and mounts restricted by admission, no list or watch.
- Gateways, proxy, web, Hindsight, agent and job pods: no rights, `automountServiceAccountToken: false`. Probe, backup, restore, purge service accounts are isolated; serving cannot impersonate or use them.
- No cluster-scoped reads: `storage.className`, `runtime.runtimeClassName`, `compute.runtimeClassName` come from values (A4, A5), proven by `PO-STOR-01`, `PO-RTC-01` within 120 s naming the class. A unit test fails the build on requests for `storageclasses`, `runtimeclasses`, `nodes`, `namespaces`, `customresourcedefinitions` or `clusterroles`. CNPG: API discovery of `postgresql.cnpg.io/v1` and server-side dry run, never list CRDs.
- No `PriorityClass`; GPU nodes by labels and tolerations (`PO-GPU-01`).
- Both namespaces labelled `pod-security.kubernetes.io/enforce: restricted` (A1): non-root, no escalation, capabilities dropped, seccomp `RuntimeDefault`.

## 11.11 Secrets, keys and service accounts outside Kubernetes

Referenced by name: IdP `idp.clientSecretRef`; separate database credentials and S3 identities; KMS KEK wrap/unwrap only; provider keys only in the gateway; Mattermost `channels.mattermost.botTokenSecret`, moved into the vault at first start; tool credentials envelope-encrypted in the vault, materialised per call; pull secret `global.imagePullSecrets`.

## 11.12 Responsibilities (RACI)

One "A" per activity; R named where different.

- **Operator:** `hub.host`, ingress certificate (R Network); CA ConfigMap, rotation restart; admin, auditor, team groups and members, `IdpStatus` adapter, disable test account (R Identity); model endpoints, prices, keys; quotas; values, preflight, install, postflight, waivers; upgrade, rollback, restore drill; OTLP, alert routing; Mattermost bot and webhooks (R Messenger admin); company dependency incident (R owning team).
- **Network:** firewall N1–N4, O1–O11, U1–U7.
- **Cluster:** stable gateway and proxy source addresses; namespaces, RoleBindings, ResourceQuota, Pod Security (A1–A3); class names, GPU nodes (A4, A5, A8); CNPG operator and CRDs (A6); ingress controller, CNI (A7).
- **Security:** CA bundle content; KMS key and grant; platform egress allow-list (R Operator); SIEM export, break-glass approvals.
- **Identity:** OIDC client, groups claim, lifetimes; `http_webhook` status bridge.
- **Database:** databases, roles, extensions, TLS, limits; PITR, WAL archiving, restore.
- **Storage:** bucket, versioning, lifecycle, identities.
- **Team admins:** team and job egress lists; endpoints allowed per team (no default model).

## 11.13 Handover sheet

`kumoren preflight --handover handover.yaml` refuses empty required fields. Owners and fields:

- Network, cluster: `hub.host`, ingress class, TLS secret; gateway and proxy source addresses.
- Cluster: pod ranges, gateway egress method, CNI/IPAM capacity evidence §14.3.3; StorageClass, RuntimeClasses, GPU labels.
- Security: CA ConfigMap and fingerprints; KMS endpoint and key; recovery authority §13.6.6; with operator: platform allow-list, `audit.retention`, `backup.retention`.
- Identity: IdP issuer, client id, admin and auditor groups, test principal, adapter.
- Database: endpoints, names, PITR. Storage: bucket, endpoint, path style, versioning, lifecycle, backup location, role and prefix mappings.
- Operator: model endpoints (may be empty); Mattermost URL and bot. Monitoring: OTLP (SIEM: security); N5 scrape evidence.

## 11.14 Failure of company dependencies

Codes: [§4.9](04-planes-and-contracts.md#49-error-catalogue).

- IdP: no logins; browser sessions end at next refresh; background starts deferred up to `background.idpDeferMax`, then cancelled.
- PostgreSQL: hub refuses turns (`503`); standby cannot take over; agents finish the current model call, then wait; nothing written elsewhere.
- Object store: agents run but cannot sleep; jobs finish, uploads retried; `save_failed` past the retry window.
- KMS: credentialed tool calls fail `credential_unavailable`; model calls and chat continue.
- DNS: gateways and proxy fail per request; admin screen names the host.
- Model endpoint: `degraded` or `unreachable`; turns fail clearly; no fallback.
- Egress upstream proxy: only proxied tool calls fail.

## 11.15 Acceptance

1. Rendered default NetworkPolicies match §11.3 (source, destination, port); an extra or missing rule fails the build.
2. Postflight proves every §11.3.5 path with probe pods and reports each result.
3. `PF-CA-01` passes only with the bundle; `curl`, `pip`, `git` in `terminal` reach an allowed internal host via the proxy without flags; a team agent cannot invoke the shell; revocation with an open gateway connection denies the next request server-side, zero protected bytes or upstream actions.
4. The schema rejects values disabling TLS verification.
5. Install and postflight succeed with namespaced `admin` only; API server audit shows no Kumoren request to `storageclasses`, `runtimeclasses`, `nodes` or `customresourcedefinitions`.
6. A wrong class name fails postflight, naming the class, within the check timeout.
7. Agent and job pods hold no S3, database or provider credentials; direct and proxied S3 fail; handles cannot list, delete, change method or key; serving cannot list, read or delete historical versions; each role boundary probed independently.
8. A `job:<job_id>` read succeeds only for the bound version, purpose and principal; another object or a revoked handle gets zero bytes; direct S3 URLs are refused.
9. Unlisted hosts get `403` and one audit row; a listed host resolving to a private address outside `egress.internalHosts` is refused.
10. Each required handover field has one owner; empty fields block preflight.
11. Each §11.14 failure, exercised once on the minimal stand (chapter 16), behaves as stated.

## 11.16 Open questions

- Port ranges; status bridge need; egress address method (egress nodes or CNI).

## 11.17 Decision records

- [ADR-0011](../adr/0011-install-helm-without-operator.md), [ADR-0022](../adr/0022-background-start-check-and-revocation.md), [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md), [ADR-0029](../adr/0029-backup-and-restore-topology.md), [ADR-0030](../adr/0030-model-endpoints-gateway-no-default.md), [ADR-0032](../adr/0032-install-checks-split-oidc-default.md).
