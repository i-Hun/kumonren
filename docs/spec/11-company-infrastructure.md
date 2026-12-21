# 11. Company infrastructure

Company prerequisites and owners (B12). Checks: [chapter 12](12-installation.md#126-preflight-external-before-install).

## 11.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table); Kubernetes NetworkPolicy, RBAC (`Role`, `RoleBinding`, `SelfSubjectRulesReview`), `ResourceQuota` are adopted. Company infrastructure is zone Z7; upstreams are Z6.

## 11.2 Principles

1. Every network path is in §11.3; others are blocked by NetworkPolicy or the egress proxy.
2. Only the hub uses application databases. Nothing dials into agent or job pods.
3. Models via the model gateway, MCP via the MCP gateway, other HTTP via the egress proxy.
4. The company CA bundle is added to every trust store; TLS verification is never off.
5. Namespace-scoped rights only; cluster-scoped needs the cluster-admin step.
6. Names in values, proof by probes: never discovered by listing.
7. One accountable owner per prerequisite: one "A" per row in 11.12; an empty owner field in the 11.13 handover sheet blocks the install.

## 11.3 Ports and permissions matrix

Ports are chart defaults, changeable in values; NetworkPolicies are generated from the same values. "Opens" = company function allowing the path outside the namespace; "chart" = the chart's own NetworkPolicy. Single-node (Compose): the company opens only rows marked `*`.

Format: `# source → destination: port, protocol; purpose; opens`.

### 11.3.1 Inbound to the Kumoren namespace

- N1* browsers (Z0) → ingress → hub `web`: 443→8080, HTTPS (HTTP/1.1 or 2); UI assets, unbuffered SSE, `/api/v1`, `/auth/callback`; network team, cluster team (ingress).
- N2* MCP clients, scripts → same: 443→8080, HTTPS; API tokens, MCP; network team.
- N3* Mattermost → same: 443→8080, HTTPS; `/hooks/mattermost/*`; network team, messenger admin registers URL.
- N4* company webhook senders → same: 443→8080, HTTPS; `/hooks/tasks/*`, signed per trigger; network team.
- N5 company monitoring → hub, gateways, egress proxy: 9090, HTTP; `/metrics`, no data or secrets; chart, monitoring team.
- N6 kubelet → every pod: probe ports, HTTP or `exec`; `agent` uses `exec` only; chart.
- N7 browsers → bundled Keycloak via own ingress: 443→8443, HTTPS; chart, identity team.
- No inbound path to agent or job pods; no external path to the Runtime API, gateways or Hindsight.

### 11.3.2 Inside the Kumoren namespaces

All opened by the chart.

- I1 agent pod (`agent`, Z3) → hub `runtime` (leader): 8443, HTTPS, HTTP/2, NDJSON; Runtime API v1 ([§4.5](04-planes-and-contracts.md#45-runtime-api-v1)).
- I2 agent pod → model gateway: 4000, HTTPS, OpenAI-compatible, SSE; turn token.
- I3 agent pod → MCP gateway: 8090, HTTPS, MCP Streamable HTTP; turn token.
- I4 agent and job pods → egress proxy: 4750, `CONNECT` over mTLS (TLS end to end); all other outbound HTTPS.
- I5 model gateway → hub `internal`: 8444, mTLS; reservation, settlement, usage, audit, endpoint registry.
- I6 MCP gateway → hub `internal`: 8444, mTLS; per-call grants, decisions, audit.
- I7 egress proxy → hub `internal`: 8444, mTLS; allow-list per pod identity, denial audit.
- I8 hub → Hindsight: 8888, HTTP, mTLS when `hindsight.tls.enabled`; only the hub calls Hindsight.
- I9 hub → hub pods: 8444, mTLS; leader forwarding; no Erlang distribution in v1 ([ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md)).
- I10 job pod (`kumoren-compute`, Z5) → hub `runtime`: 8443, HTTPS; transfers, heartbeat, finish report with the job grant (cross-namespace).
- I11 job pod → model gateway: 4000, HTTPS; only with a model grant in the spec.
- I12 bundled Keycloak → its database: 5432, PostgreSQL over TLS; chart or database team.
- I13 hub and identity probes → bundled Keycloak: 8443, HTTPS, issuer validated; disable test uses a separate test-only identity.
- `web`, `runtime`, `internal` are separate ports; agents are denied `web` admin and `internal` (`PO-NET-01`).

### 11.3.3 Outbound from the Kumoren namespaces to company infrastructure (Z7)

- O1* hub → PostgreSQL primary (pooler or direct): 5432 (pooler often 6432), TLS required; database team (`pg_hba`), network team.
- O2* hub → PostgreSQL **direct**: 5432, TLS; leadership and `LISTEN`, never a transaction pooler ([§4.11.1](04-planes-and-contracts.md#4111-connection-classes)); database team.
- O3* Hindsight → its database: 5432, TLS; database team.
- O4* hub → OIDC IdP: 443, HTTPS; login, refresh, `IdpStatus` (`oidc_refresh`); identity, network teams.
- O5 hub → IdP admin API or status bridge: 443, HTTPS (mTLS for `http_webhook`); identity team.
- O6a hub admission, restriction writer, recovery identities → independent deny authority (§13.6.6): 443, mutual TLS; writer appends conditionally, restore verifies read-only; no rewind or deletion; security, network teams.
- O6* hub → S3: 443, HTTPS; storage, network teams.
- O7 agent and job pods → S3: denied; use I1 or I10.
- O8 bundled CloudNativePG backup and recovery clients → isolated hub backup listener: 8444, mTLS; only the hub backup process reaches S3 via O6; chart.
- O9 hub → KMS plugin: 443 or plugin port, mTLS where supported; wrap/unwrap only; security team.
- O10 hub, gateways, Hindsight → OTLP collector: 4317 (gRPC) or 4318 (HTTP), TLS; only if `telemetry.otlp.endpoint` set; monitoring team.
- O11 hub → SIEM or log collector: HTTPS or syslog over TLS; security team.
- O12 every pod → cluster DNS: 53 UDP and TCP; no object-storage exception; chart, cluster team.
- O13 hub → Kubernetes API: 443 or 6443, HTTPS; namespaced objects in the two namespaces only; cluster team (11.10).

### 11.3.4 Outbound to upstreams (Z6)

- U1* model gateway → each registered endpoint: 443 or URL port, HTTPS; provider keys only here; network team, endpoint owner.
- U2* MCP gateway → remote MCP servers, tool APIs: 443, HTTPS; network team, tool owners.
- U3* hub → Mattermost: 443, HTTPS, WebSocket; network team, messenger admin.
- U4* egress proxy → allow-listed hosts: 443, HTTPS via `CONNECT`; network team, team admins (lists).
- U5 egress proxy → company upstream proxy: per proxy, HTTP `CONNECT`; network team.
- U6 hub → image registry: 443, HTTPS; digest checks only; registry owner.
- U7 kubelet of agent and compute nodes → image registry: 443, HTTPS; image pulls; cluster team, registry owner.

### 11.3.5 Paths that must be refused

- Agent and job pods → object store incl. virtual-host aliases, direct or proxied: denied (`PO-NET-01`, `PO-OBJ-01`).
- → PostgreSQL, any port: refused or timed out (`PO-NET-01`).
- → any model endpoint directly: refused (`PO-NET-01` with the first registered endpoint).
- → hub `web` admin and `internal`: refused (`PO-NET-01`).
- → unlisted host: direct refused by NetworkPolicy; via proxy `403`, audited (`PO-NET-01`, `PO-OUT-01`).
- Agent pod → another agent pod: refused (`PO-NET-01`).
- `terminal` → Kubernetes API: refused, no token (`PO-POD-01`).
- Any pod → project domains (telemetry, update checks): no request (`PO-OUT-01`).

## 11.4 DNS

- Company provides `hub.host` resolving to the ingress, and in-namespace resolution of the IdP issuer, PostgreSQL pooler and direct, object store, KMS, model endpoints, Mattermost and allow-listed hosts.
- Virtual-host S3 (`<bucket>.<endpoint>`) needs a wildcard record, else `objectStore.pathStyle: true`. DNS, TLS and request signing are verified from the hub and its preflight (`PF-S3-03`), never from agent or job pods.
- No own DNS zone needed. Preflight resolves inside the namespace (`PF-DNS-01`) and names the failing host.
- The proxy refuses private resolved addresses unless in `egress.internalHosts`. Gateways respect TTLs.

## 11.5 TLS and the CA bundle

- ConfigMap `global.caBundle.configMap`, key `ca.crt` (PEM roots and intermediates); security owns content, operator installs it.
- Consumers: hub (HTTP clients; Postgrex `sslmode=verify-full`); model gateway `SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE`; MCP gateway and proxy at the default path; Hindsight `sslrootcert`; agent and job pods mount `/etc/ssl/certs/ca-certificates.crt` read-only with `SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE`, `NODE_EXTRA_CA_CERTS`, `GIT_SSL_CAINFO`. The hub copies the ConfigMap to the compute namespace with a content hash label.
- The bundle is added to, never replaces, the system store.
- No `insecureSkipVerify`, no `sslmode=require` without verification; plaintext only via `allow_plaintext` (warning).
- A TLS-intercepting U5 is supported only if its CA is in the bundle. The proxy never intercepts TLS; it filters on the `CONNECT` host and SNI.
- Rotation: bundle hash in the pod template by explicit upgrade, digest verified on every replacement, stale agents and jobs recreated; editing the ConfigMap alone is a failed rotation. New root added before any switch; old removed after.
- `PF-CA-01` names failing host and missing issuer.
- Ingress certificate `ingress.tls.secretName`: company or cert-manager; Kumoren runs no ACME client.

## 11.6 Identity provider (OIDC)

- Company IdP by default ([ADR-0032](../adr/0032-install-checks-split-oidc-default.md)); bundled Keycloak otherwise.
- Confidential client, code flow with PKCE, exact redirect `https://<hub.host>/auth/callback`, post-logout redirect `https://<hub.host>/`, scopes `openid profile email groups offline_access`.
- Groups claim (default `groups`) in ID token or userinfo, nested groups flattened.
- Access tokens 5–15 min; refresh every `session.refreshMinutes` (15); refresh tokens revoked when an account is disabled.
- Groups `idp.adminGroup`, `idp.auditorGroup`, team groups; test principal `idp.status.testPrincipal`.
- `IdpStatus` adapter ([§5.6](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check)): `oidc_refresh`, `keycloak_admin`, `http_webhook` (mTLS) or `none` (background disabled).
- No LDAP bind, SCIM or IdP write access; users created at first login.

## 11.7 PostgreSQL

- Hub database (schemas `hub`, `oban`), owner `kumoren_owner` NOLOGIN. Only the isolated migration Job assumes ownership. Serving `kumoren_hub` is a non-owner without owner membership, DDL, BYPASSRLS or grant option; audit INSERT and scoped SELECT only. Migration credentials stay out of serving pod templates.
- Hindsight `kumoren_memory` uses a different database (`PF-DB-05`); Keycloak `kumoren_keycloak` only with `idp.mode: keycloak`.
- `PO-DB-01` checks effective inherited and PUBLIC privileges after every migration: as runtime, SET ROLE to owner, self-grant, UPDATE, DELETE, TRUNCATE and audit trigger removal must all fail (`db_role_invalid`, [§12](12-installation.md)).
- PostgreSQL 16+, `sslmode=verify-full`, `pgvector` (Hindsight), `pgcrypto` (hub) (`PF-DB-02`), PITR (`PF-DB-07`), synchronous HA ([ADR-0029](../adr/0029-backup-and-restore-topology.md)).
- Leadership and `LISTEN` use a direct endpoint; a pooler fronts only `database.url`, never `database.directUrl` (`PF-DB-04`).
- Connections sized per §14.3.6; reject a shared HA server sized only for the hub.
- Nonzero `statement_timeout` and `idle_in_transaction_session_timeout` on every mutation path, including `SET LOCAL` in pooled transactions. An independent transaction watchdog terminates verified Hub backends (backend and transaction identity, not PID) on reserved connections, without superuser. Without enforcement, fenced writes block; never bypass the fence for the 30 s dispatch target.
- One `Repo.transaction` per change: parameterized SQL, durable outbox, `Oban.insert`; no network I/O inside ([§18.3.2](18-repositories.md#1832-kumoren-hub--control-plane)).
- Bundled CloudNativePG requires operator and CRDs (A6); the chart holds `Cluster`, `Backup`, `ScheduledBackup` in the namespace only; O8 terminates at the hub backup process, accepting only authenticated cluster-bound streams.

## 11.8 Object storage

- Prefixes `snapshots/`, `jobs/<job_id>/`, `inputs/`, `uploads/`, `skills/`, `knowledge/`; `backup.target/` (default `backup/`); `backup.target/journal/` append-only, never the current head; `kumoren-preflight/<run>/` cleaned by version ID.
- The hub (incl. its probe, backup, recovery and erasure processes) is the only S3 client. Handles are exact-object, one-method (15 min, within the job deadline), bound to principal, purpose and version for `job:<job_id>`, rechecked before each GET, range and retry. No credentials, redirects or pre-signed URLs to callers; no caller lists or deletes.
- The hub limits uploads, verifies digests, aborts incomplete multipart writes and rejects outputs above the single-PUT limit when multipart is unavailable.
- Maintenance credentials are never mounted in or readable by the serving hub; each run is audited and its credentials expire.

| Identity | Maximum permissions | Boundary |
|---|---|---|
| Serving | `GetObject`, `PutObject`, `DeleteObject`, `AbortMultipartUpload`, `ListBucket` | data prefixes, not backup or probes; delete only marks |
| Backup writer | `PutObject`, `AbortMultipartUpload` | fresh keys under `backup.target`; no overwrite, read or delete |
| Restore | `ListBucketVersions`, `GetObjectVersion` | approved source prefixes and backup set; read-only |
| Purge | `ListBucketVersions`, `DeleteObjectVersion` | exact target keys; never backup, journal or other tenants; no read |
| Probe | `GetBucketVersioning`, `ListBucket`, `PutObject`, `GetObject`, `DeleteObject`, `AbortMultipartUpload`, `ListBucketVersions`, `GetObjectVersion`, `DeleteObjectVersion` | versioning per bucket; rest under a unique probe prefix |

- Restores write as the destination hub identity; drills purge an isolated copy. Production policies pass a separate scope check; a probe credential proves no other role.
- Versioning required for production and pilot (`PF-S3-02`); only a disposable trial may warn, never claiming historical recovery or verified purge.
- Lifecycle expires non-current versions after `backup.retention` (storage team); Kumoren reports a mismatch only.
- O6 only from hub workloads; the store is excluded from proxy allow-lists (`PO-OBJ-01`). Object lock retention ≥ `backup.retention`.

## 11.9 Egress

- Smokescreen; per-pod mTLS client certificates from the chart CA, valid for the wake or job.
- Loopback CONNECT listener via a supervised tunnel; identity mounted for the tunnel only, never in the shell; policy bound to the authenticated pod, never a forwarded header.
- `PO-NET-01`: a permitted connection succeeds; plaintext on I4, missing or expired certificates and spoofed roles are rejected; no fallback when the tunnel or policy lookup fails, including via U5.
- Lists narrow: `egress.allowList` → team subsets → job `egress` ([§10](10-models-and-compute.md)). Outside the list: `403` and an audit row (agent, job, host, time). No learning mode.
- Network team allows 443 from proxy source addresses to listed hosts or U5, and from gateways to endpoints and tools; source addresses stable via egress nodes or CNI egress gateway.
- Delivery profiles ([§12.10](12-installation.md)): deny undeclared egress incl. DNS, direct, proxies and node pulls; `standard` declares release sources for installer and node pulls only; `offline` keeps everything internal. Flow and denial records for `PO-OUT-01`.

## 11.10 Kubernetes RBAC

| Identity | Scope | Rights |
|---|---|---|
| installer | `kumoren`, `kumoren-compute` | `admin` ClusterRole by RoleBinding (A2; CNPG verbs A6) |
| `kumoren-preflight` | release namespace | get named probe Secrets and CA ConfigMap; get/patch own report (A2b) |
| `kumoren-hub` | `kumoren` | `pods`, `persistentvolumeclaims`, `configmaps`, `services`, `events`: create, get, list, watch, delete; `pods/log` get |
| `kumoren-hub` | `kumoren-compute` | `jobs.batch`, `pods`, `configmaps`: create, get, list, watch, delete; `pods/log` get; `secrets` create only |
| gateways, proxy, web, Hindsight, agent and job pods | own | none; `automountServiceAccountToken: false` |

- Secrets: create with owner-reference cleanup, type and mounts restricted by admission; no list or watch. Probe, backup, restore and purge service accounts are isolated; serving cannot impersonate or use them.
- No cluster-scoped reads: `storage.className`, `runtime.runtimeClassName`, `compute.runtimeClassName` come from values (A4, A5), proven by `PO-STOR-01`, `PO-RTC-01` within 120 s naming the class.
- A unit test fails the build on requests for `storageclasses`, `runtimeclasses`, `nodes`, `namespaces`, `customresourcedefinitions` or `clusterroles`. CNPG: API discovery of `postgresql.cnpg.io/v1` and server-side dry run, never list CRDs.
- No `PriorityClass`; GPU nodes by labels and tolerations (`PO-GPU-01`).
- Pod Security: both namespaces labelled `pod-security.kubernetes.io/enforce: restricted` (A1): non-root, no escalation, capabilities dropped, seccomp `RuntimeDefault`.

## 11.11 Secrets, keys and service accounts outside Kubernetes

- Referenced by name: IdP secret `idp.clientSecretRef`; separate database credentials; separate S3 identities; KMS KEK wrap/unwrap only; provider keys in the gateway only; Mattermost bot token `channels.mattermost.botTokenSecret` moved into the vault at first start; tool credentials envelope-encrypted in the vault, materialised per call; pull secret `global.imagePullSecrets`.

## 11.12 Responsibilities (RACI)

One "A" per row. Format: activity — A; R if different.

1. `hub.host`, ingress certificate — Operator; R Network.
2. Firewall N1–N4, O1–O11, U1–U7 — Network.
3. Stable gateway and proxy source addresses — Cluster.
4. CA bundle content — Security.
5. CA ConfigMap, rotation restart — Operator.
6. OIDC client, groups claim, lifetimes — Identity.
7. Admin, auditor, team groups and members — Operator; R Identity.
8. `IdpStatus` adapter, disable test account — Operator; R Identity.
9. `http_webhook` status bridge — Identity.
10. Databases, roles, extensions, TLS, limits — Database.
11. PITR, WAL archiving, restore — Database.
12. Bucket, versioning, lifecycle, identities — Storage.
13. KMS key and grant — Security.
14. Namespaces, RoleBindings, ResourceQuota, Pod Security (A1–A3) — Cluster.
15. Class names, GPU nodes (A4, A5, A8) — Cluster.
16. CNPG operator and CRDs (A6) — Cluster.
17. Ingress controller, CNI (A7) — Cluster.
18. Platform egress allow-list — Security; R Operator.
19. Team and job egress lists — Team admins.
20. Model endpoints, prices, keys — Operator.
21. Endpoints allowed per team (no default model) — Team admins.
22. Quotas — Operator.
23. Values, preflight, install, postflight, waivers — Operator.
24. Upgrade, rollback, restore drill — Operator.
25. SIEM export, break-glass approvals — Security.
26. OTLP, alert routing — Operator.
27. Mattermost bot and webhooks — Operator; R Messenger admin.
28. Company dependency incident — Operator; R owning team.

## 11.13 Handover sheet

`kumoren preflight --handover handover.yaml` refuses empty required fields. Fields (owner): `hub.host`, ingress class, TLS secret (network, cluster); pod ranges, gateway egress method (cluster); CNI/IPAM capacity evidence §14.3.3 (cluster); gateway and proxy source addresses (cluster, network); CA ConfigMap and fingerprints (security); IdP issuer, client id, admin and auditor groups, test principal, adapter (identity); database endpoints, names, PITR (database); bucket, endpoint, path style, versioning, lifecycle, backup location, role and prefix mappings (storage); KMS endpoint and key (security); StorageClass, RuntimeClasses, GPU labels (cluster); platform allow-list (security, operator); model endpoints, may be empty (operator); OTLP, SIEM (monitoring, security); N5 scrape evidence (monitoring); Mattermost URL and bot (operator); `audit.retention`, `backup.retention` (security, operator); recovery authority §13.6.6 (security).

## 11.14 Failure of company dependencies

Codes: [§4.9](04-planes-and-contracts.md#49-error-catalogue).

- IdP: no logins; browser sessions end at next refresh; background starts deferred up to `background.idpDeferMax`, then cancelled.
- PostgreSQL: hub refuses turns (`503`); standby cannot take over; agents finish the current model call, then wait; nothing written elsewhere.
- Object store: agents run but cannot sleep; jobs finish, artifact uploads retried; `save_failed` past the retry window.
- KMS: credentialed tool calls fail `credential_unavailable`; model calls and chat continue.
- DNS: gateways and proxy fail per request; admin screen names the host.
- Model endpoint: `degraded` or `unreachable`; turns fail clearly; no fallback.
- Egress upstream proxy: proxied tool calls fail; nothing else affected.

## 11.15 Acceptance

1. Rendered default NetworkPolicies match §11.3 rows (source, destination, port); an extra or missing rule fails the build.
2. Postflight proves every §11.3.5 row with probe pods; the report lists each path and result.
3. `PF-CA-01` passes only with the bundle; `curl`, `pip`, `git` in `terminal` reach an allowed internal host via the proxy without flags; a team agent cannot invoke the shell; revoking with a gateway connection open denies the next request server-side with zero protected bytes or upstream actions.
4. Values disabling TLS verification are rejected by the schema.
5. Install and postflight succeed with namespaced `admin` only; API server audit shows no Kumoren request to `storageclasses`, `runtimeclasses`, `nodes` or `customresourcedefinitions`.
6. A wrong class name fails postflight naming the class within the check timeout.
7. Agent and job pods hold no S3, database or provider credentials; direct and proxied S3 fail; handles cannot list, delete, change method or key; serving cannot list, read or delete historical versions; role boundaries probed independently.
8. A `job:<job_id>` read succeeds only for the bound version, purpose and principal; another object or after revocation gets zero bytes; direct S3 URLs are refused.
9. Unlisted hosts get `403` and one audit row; a listed host resolving to a private address outside `egress.internalHosts` is refused.
10. Each required handover field has one owner; empty fields block preflight.
11. Each §11.14 failure is exercised once on the minimal stand (chapter 16) and matches.

## 11.16 Open questions

- Port ranges; status bridge need; egress address method (egress nodes or CNI).

## 11.17 Decision records

- [ADR-0011](../adr/0011-install-helm-without-operator.md), [ADR-0022](../adr/0022-background-start-check-and-revocation.md), [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md), [ADR-0029](../adr/0029-backup-and-restore-topology.md), [ADR-0030](../adr/0030-model-endpoints-gateway-no-default.md), [ADR-0032](../adr/0032-install-checks-split-oidc-default.md).
