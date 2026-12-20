# 11. Company infrastructure

Purpose. This chapter lists everything Kumoren needs from the company that installs it: network
paths and ports, the CA bundle, the OIDC identity provider, PostgreSQL, the S3-compatible object
store, DNS, outbound access (egress), KMS, and the Kubernetes rights of the namespace. It ends with
a responsibility matrix (RACI) between the company's own teams and the Kumoren operator, so that
every prerequisite has exactly one accountable owner before the install starts. The chapter is the
input of the external checks in [12-installation.md](12-installation.md#126-preflight-external-before-install)
and covers the infrastructure part of review **B12**; the check split itself, the cluster-admin step
and the clean-namespace test are specified in chapter 12 and
[ADR-0032](../adr/0032-install-checks-split-oidc-default.md).

Terms follow the glossary of the specification. "Company" is the organisation that runs Kumoren on
its own infrastructure. "Kumoren operator" is the person or small team that installs and runs the
Kumoren release (chapter 2 calls this role the platform admin when acting in the product). Company
teams are named by function (network, identity, database, storage, security, cluster), because
every company splits them differently; a company may merge several functions into one team.

## 11.1 Building blocks and provenance

| Building block | Provenance |
|---|---|
| Kubernetes NetworkPolicy, RBAC (`Role`, `RoleBinding`, `SelfSubjectRulesReview`), `ResourceQuota` | Kubernetes — adopt — https://github.com/kubernetes/kubernetes |
| OpenID Connect discovery, authorization code flow, refresh | OpenID Connect Core 1.0 — adopt — https://openid.net/specs/openid-connect-core-1_0.html |
| PostgreSQL 16+ (external or bundled) | PostgreSQL — adopt — https://www.postgresql.org/ |
| pgvector (Hindsight database) | pgvector — adopt — https://github.com/pgvector/pgvector |
| S3 API (versioning, version IDs, prefix policies) | Amazon S3 API — adopt — https://docs.aws.amazon.com/AmazonS3/latest/API/Welcome.html |
| Egress proxy | Smokescreen — adopt — https://github.com/stripe/smokescreen (confirmed in 11.9) |
| CA bundle injection into every component and pod | own, no reference |
| Ports and permissions matrix, RACI | own, no reference |
| KMS key provider plugin | own, no reference ([05-identity-and-security.md#5112-envelope-encryption](05-identity-and-security.md#5112-envelope-encryption)) |

The trust zones Z0–Z7 used below are defined in
[04-planes-and-contracts.md](04-planes-and-contracts.md). This chapter adds no zone. Company
infrastructure is zone Z7; model endpoints, MCP servers and the messenger are zone Z6.

## 11.2 Principles

1. **Every network path is listed.** A connection not in the matrix of 11.3 is a defect. Either the
   chart's NetworkPolicies block it or the egress proxy refuses it. Postflight proves the main
   denials with probe pods (`PO-NET-01`, `PO-OUT-01`).
2. **Only the hub accesses application and queue schemas.** Separate services use only their own
   databases (§11.7); backup clients use O8. Agents, jobs and gateways never get a database
   credential ([04-planes-and-contracts.md](04-planes-and-contracts.md), rule 2).
3. **Agent and job pods dial out, never in.** Nothing connects to an agent or job pod. They reach the
   hub Runtime API, the gateways, and the egress proxy. Nothing else.
4. **Upstream access goes through a gateway.** Model endpoints are reached only from model gateway
   pods. MCP servers are reached only from MCP gateway pods. Other outbound HTTP goes through the
   egress proxy with a host allow-list. The company firewall can therefore whitelist a few source
   pods instead of the whole agent pool.
5. **Company trust store, added, not replaced.** The company CA bundle is added to the system trust
   store of every component and pod. TLS verification is never switched off in the company profile.
6. **Namespace rights only.** The install and the running hub use namespace-scoped rights. Anything
   cluster-scoped is a one-time cluster-admin step
   ([12-installation.md#124-cluster-admin-step-once-before-the-install](12-installation.md#124-cluster-admin-step-once-before-the-install)).
7. **Names in values, proof by probes.** The company tells the operator names (StorageClass,
   RuntimeClass, hosts, buckets, groups). Kumoren never discovers cluster-scoped objects by listing
   them; it proves that the given names work.
8. **One accountable owner per prerequisite.** The RACI in 11.12 has exactly one "A" per row. An
   install whose handover sheet (11.13) has an empty owner field does not start.

## 11.3 Ports and permissions matrix

The ports below are **chart defaults**. Each one can be changed in values. The NetworkPolicies of the
chart are generated from the same values, so a changed port stays consistent. "Who opens" names
the company function that must allow the path outside the namespace, for example in a corporate
firewall, a database `pg_hba` rule, a bucket policy or an IdP client registration. "Chart" means
the Kumoren chart's own NetworkPolicy opens it inside the cluster and nobody else has to act.
Single-node mode (Compose) uses the same ports on one host; there the company network team opens
only rows marked with an asterisk (*), because the other paths stay inside one host.

### 11.3.1 Inbound to the Kumoren namespace

| # | Source | Destination | Port | Protocol | Purpose | Who opens |
|---|---|---|---|---|---|---|
| N1* | user browsers (Z0) | ingress controller → hub `web` Service | 443 → 8080 | HTTPS (HTTP/1.1 or HTTP/2) | web UI static assets, unbuffered SSE event stream via Wisp/Mist, REST API `/api/v1`, OIDC callback `/auth/callback` | network team (firewall, load balancer), cluster team (ingress) |
| N2* | external MCP clients, scripts (Z0) | same ingress → hub `web` | 443 → 8080 | HTTPS | API tokens and MCP access to the hub | network team |
| N3* | Mattermost server (Z0/Z6) | same ingress → hub `web` | 443 → 8080 | HTTPS | outgoing webhooks and interactive actions (approval card buttons) at `/hooks/mattermost/*` | network team; messenger admin registers the URL |
| N4* | company webhook senders (CI, ticketing) | same ingress → hub `web` | 443 → 8080 | HTTPS | task triggers of type `webhook` at `/hooks/tasks/*`, signed with a per-trigger secret | network team |
| N5 | company monitoring (Prometheus or an agent) | hub, gateways, egress proxy | 9090 | HTTP | metrics `/metrics`; no data, no secrets | chart (namespace label from values), monitoring team |
| N6 | kubelet | every pod | probe ports | HTTP or `exec` | liveness and readiness; the `agent` container uses `exec` probes only | chart |
| N7 | browsers | bundled Keycloak via dedicated ingress | 443 → 8443 | HTTPS | interactive login under the configured issuer | chart and identity team |

No other inbound path exists. In particular there is no inbound path to agent pods or job pods, and
no external path to the Runtime API, the gateways or Hindsight.

### 11.3.2 Inside the Kumoren namespaces

| # | Source | Destination | Port | Protocol | Purpose | Who opens |
|---|---|---|---|---|---|---|
| I1 | agent pod (`agent` container, Z3) | hub `runtime` Service (leader only) | 8443 | HTTPS, HTTP/2, NDJSON | Runtime API v1: scoped hub object transfers, register, turns, events, checkpoints, resume ([04-planes-and-contracts.md#45-runtime-api-v1](04-planes-and-contracts.md#45-runtime-api-v1)) | chart |
| I2 | agent pod | model gateway Service | 4000 | HTTPS, OpenAI-compatible, SSE streaming | model calls with the turn token ([10-models-and-compute.md](10-models-and-compute.md)) | chart |
| I3 | agent pod | MCP gateway Service | 8090 | HTTPS, MCP Streamable HTTP | tool calls with the turn token | chart |
| I4 | agent pod and job pods | egress proxy Service | 4750 | `CONNECT` over mTLS (§11.9) (TLS end to end) | all other outbound HTTPS, filtered by host allow-list | chart |
| I5 | model gateway | hub `internal` Service | 8444 | HTTPS, mTLS (chart-issued certificates) | reservation, settlement, usage and audit reports; endpoint registry pull | chart |
| I6 | MCP gateway | hub `internal` Service | 8444 | HTTPS, mTLS | per-call grant materialisation, decisions, audit | chart |
| I7 | egress proxy | hub `internal` Service | 8444 | HTTPS, mTLS | allow-list pull per pod identity, denial audit | chart |
| I8 | hub | Hindsight Service | 8888 | HTTP inside the namespace, mTLS when `hindsight.tls.enabled` | memory banks API; only the hub calls Hindsight ([08-memory-and-knowledge.md](08-memory-and-knowledge.md)) | chart |
| I9 | hub (standby and leader) | hub pods | 8444 | HTTPS, mTLS | leader forwarding of admin requests; no Erlang distribution between replicas in v1, leadership is in PostgreSQL ([ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md)) | chart |
| I10 | job pod (`kumoren-compute`, Z5) | hub `runtime` Service | 8443 | HTTPS | scoped hub object transfers, job heartbeat and finish report with the job grant | chart (cross-namespace policy) |
| I11 | job pod | model gateway Service | 4000 | HTTPS | model calls of a job, only if the spec asks for a model grant | chart |
| I12 | bundled Keycloak (option) | its own database | 5432 | PostgreSQL over TLS | Keycloak state | chart, or database team if external |
| I13 | hub and identity probes | bundled Keycloak | 8443 | HTTPS, issuer name validated | discovery, tokens, keys and authorized status calls; disable uses separate test-only identity | chart |

The hub's `web`, `runtime` and `internal` listeners are separate ports on purpose. A NetworkPolicy
can then allow agent pods to reach `runtime` and still deny them `web` admin endpoints and the
`internal` port. Postflight `PO-NET-01` tests that denial.

### 11.3.3 Outbound from the Kumoren namespaces to company infrastructure (Z7)

| # | Source | Destination | Port | Protocol | Purpose | Who opens |
|---|---|---|---|---|---|---|
| O1* | hub pods | PostgreSQL primary (pooler or direct) | 5432 (pooler often 6432) | PostgreSQL, TLS required | hub and Oban schemas, transactional pool | database team (`pg_hba`, firewall), network team |
| O2* | hub pods | PostgreSQL primary, **direct** endpoint | 5432 | PostgreSQL, TLS | advisory-lock leadership and `LISTEN`; must not be a transaction-mode pooler ([04-planes-and-contracts.md#4111-connection-classes](04-planes-and-contracts.md#4111-connection-classes)) | database team |
| O3* | Hindsight pod | Hindsight database (own database, same or other cluster) | 5432 | PostgreSQL, TLS | memory banks, pgvector | database team |
| O4* | hub pods | OIDC IdP (discovery, token, JWKS, userinfo) | 443 | HTTPS | login, refresh every `session.refreshMinutes`, `IdpStatus` (`oidc_refresh`) | identity team, network team |
| O5 | hub pods | IdP admin API or company status bridge | 443 | HTTPS (mTLS for `http_webhook`) | `IdpStatus` adapters `keycloak_admin` or `http_webhook` ([05-identity-and-security.md](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check)) | identity team |
| O6a | Hub admission, restriction writer and recovery identities | independent deny authority (§13.6.6) | 443 | mutually authenticated HTTPS | scoped current-head and barrier checks; conditional append for writer only, read-only chain verification for restore; no rewind or deletion | security and network teams |
| O6* | hub pods | S3 endpoint | 443 | HTTPS, S3 API | snapshots, artifacts, logs, uploads, skill bundles, knowledge Git store, replay journal, backups | storage team, network team |
| O7 | agent and job pods | S3 endpoint | any | denied | use I1 or I10 even for uploads and public skill bundles | chart and network team |
| O8 | bundled CloudNativePG backup and recovery clients | isolated hub backup listener | 8444 | HTTPS, mTLS | stream WAL and base backups; only the hub backup process reaches S3 via O6 | chart |
| O9 | hub pods | KMS plugin endpoint | 443 or plugin port | HTTPS, mTLS where the KMS supports it | wrap and unwrap of data keys; the KEK never leaves the KMS | security team |
| O10 | hub pods, gateways, Hindsight | company OTLP collector | 4317 (gRPC) or 4318 (HTTP) | OTLP over TLS | traces and metrics, only when `telemetry.otlp.endpoint` is set | monitoring team |
| O11 | hub pods | company SIEM or log collector | per collector | HTTPS or syslog over TLS | audit export ([05-identity-and-security.md](05-identity-and-security.md)) | security team |
| O12 | every pod | cluster DNS | 53 | UDP and TCP | name resolution; no exception for object storage | chart (allows kube-dns), cluster team |
| O13 | hub pods | Kubernetes API server | 443 (or 6443) | HTTPS | create and delete agent pods, PVCs and job objects in the two namespaces; nothing cluster-scoped | cluster team (RBAC, 11.10) |

### 11.3.4 Outbound to upstreams (Z6)

| # | Source | Destination | Port | Protocol | Purpose | Who opens |
|---|---|---|---|---|---|---|
| U1* | model gateway pods | each registered model endpoint | 443 (or the URL's port) | HTTPS, OpenAI-compatible | model requests; provider keys live only here | network team; the model endpoint owner allows the gateway's source addresses |
| U2* | MCP gateway pods | registered remote MCP servers and tool APIs | 443 | HTTPS, MCP or REST | tool calls with credentials materialised per call | network team; tool owners |
| U3* | hub pods | Mattermost server | 443 | HTTPS, WebSocket | posting, reading threads, reconciliation probes | network team; messenger admin (bot account) |
| U4* | egress proxy pods | hosts on the allow-lists | 443 | HTTPS via `CONNECT` | package mirrors, Git servers, documentation sites the team allowed | network team (proxy source addresses), team admins (lists) |
| U5 | egress proxy pods | company upstream HTTP proxy | per proxy | HTTP `CONNECT` | optional chaining when the company forces all internet traffic through its own proxy | network team |
| U6 | hub pods | image registry | 443 | HTTPS | digest check of runtime images the team pins; pulls are done by the kubelet | registry owner |
| U7 | kubelet of agent and compute nodes | image registry | 443 | HTTPS | pulling chart, runtime and job images | cluster team, registry owner |

### 11.3.5 Paths that must be refused

| Source | Destination | Expected result | Proven by |
|---|---|---|---|
| agent pod, job pod | object store, including virtual-host aliases | direct and proxied paths denied; use the hub | `PO-NET-01`, `PO-OBJ-01` |
| agent pod, job pod | PostgreSQL (any port) | connection refused or timed out | `PO-NET-01` |
| agent pod, job pod | any model endpoint host directly | refused; only via model gateway | `PO-NET-01` with the first registered endpoint ([10-models-and-compute.md](10-models-and-compute.md)) |
| agent pod, job pod | hub `web` admin endpoints and hub `internal` port | refused | `PO-NET-01` |
| agent pod, job pod | internet host not on the allow-list (directly or via proxy) | direct: refused by NetworkPolicy; via proxy: `403` from the proxy, audited | `PO-NET-01`, `PO-OUT-01` |
| agent pod | another agent pod (any port) | refused | `PO-NET-01` |
| `terminal` container | Kubernetes API server | refused; no service account token is mounted | `PO-POD-01` |
| any pod | the project's domains (telemetry, update checks) | no request at all | `PO-OUT-01` |

## 11.4 DNS

**What the company provides.**

- One public name, `hub.host` (for example `kumoren.example.internal`), resolving to the ingress
  load balancer. Users, Mattermost and webhook senders use this name. The OIDC redirect URI is
  `https://<hub.host>/auth/callback`.
- Resolvable names, **from inside the namespace**, for the IdP issuer, the PostgreSQL endpoints
  (pooler and direct), the object store endpoint, the KMS plugin, every model endpoint host, the
  Mattermost server and every host on the egress allow-lists.
- If the object store uses virtual-host-style addressing (`<bucket>.<endpoint>`), the wildcard
  record for it. Otherwise set `objectStore.pathStyle: true`. Verify DNS, TLS and request signing
  from the hub including its preflight process (`PF-S3-03`), not from agent or job pods.

**Rules.**

1. Kumoren does not require an internal DNS zone of its own. Service names inside the cluster use
   cluster DNS.
2. Split-horizon DNS is allowed. Preflight runs inside the namespace so that it sees the answers the
   hub will see (`PF-DNS-01`). A name that resolves on the operator's laptop but not in the pod
   network fails preflight with the host name in the message.
3. The egress proxy resolves allowed host names itself and refuses a connection whose resolved
   address is in a private range, unless the host is listed in `egress.internalHosts`. This blocks
   DNS rebinding to internal addresses through an allowed public name.
4. TTLs are respected. The gateways do not pin addresses for longer than the record's TTL, so a
   company failover of a model endpoint by DNS works without a restart.

## 11.5 TLS and the CA bundle

Many companies issue certificates for internal services from their own certificate authority. The
IdP, the database, the object store, internal model endpoints and the messenger then present
certificates that public trust stores do not know.

**Input.** One ConfigMap named in `global.caBundle.configMap`, key `ca.crt`, containing one or more
PEM certificates (roots and, where needed, intermediates). The security team owns its content. The
Kumoren operator owns putting it into the namespace.

**What the chart does with it.**

| Consumer | How the bundle is used |
|---|---|
| hub (Gleam on BEAM/OTP) | concatenated with the system store at start; used by the HTTP clients (IdP, S3, KMS, Mattermost, `IdpStatus`) and by Postgrex (`sslmode=verify-full`) |
| model gateway (separate upstream service) | mounted and set as `SSL_CERT_FILE` and `REQUESTS_CA_BUNDLE` after concatenation with the system store; used for every endpoint whose `ca` is `bundle` |
| MCP gateway, egress proxy | concatenated store mounted at the platform default path |
| Hindsight | `sslrootcert` for its database; system store plus bundle for its HTTP clients |
| agent pods (`agent` and `terminal`) | concatenated store mounted read-only at `/etc/ssl/certs/ca-certificates.crt`, plus `SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE`, `NODE_EXTRA_CA_CERTS`, `GIT_SSL_CAINFO` set to it, so tools in `terminal` (pip, npm, git, curl) trust company hosts reached through the egress proxy |
| job pods | same mount and variables as agent pods, in the compute namespace (the ConfigMap is copied there by the hub, with a content hash label) |

**Rules.**

1. The bundle is **added** to the system store, never used instead of it. Replacing the system
   store breaks public hosts on the allow-list.
2. There is no switch that disables certificate verification in the company profile: no
   `insecureSkipVerify`, no `sslmode=require` without verification. A model endpoint served over
   plain HTTP inside the cluster is a separate, explicit `allow_plaintext` setting
   ([10-models-and-compute.md](10-models-and-compute.md)), reported as a warning.
3. TLS-intercepting company proxies (U5) are supported only if their issuing CA is in the bundle.
   The egress proxy itself does **not** intercept TLS. It filters by the host name in `CONNECT` and
   in the TLS SNI.
4. **Rotation.** The operator hashes the actual external bundle bytes into the Helm pod template
   by explicit upgrade, verifies the observed digest on every replacement, and drains/recreates
   stale agents and jobs. Editing the ConfigMap alone is a failed rotation, not proof of reload.
   The security team adds the new root **before** any service switches to a certificate it issued,
   and removes the old root only after the switch. Chapter 13 has the runbook.
5. Preflight `PF-CA-01` connects to every configured host with the concatenated store and names the
   host and the missing issuer on failure.

The ingress certificate for `hub.host` (`ingress.tls.secretName`) is a separate secret. Either the
company issues it or cert-manager in the cluster does, when the cluster team runs it. Kumoren does
not run an ACME client.

## 11.6 Identity provider (OIDC)

The company's OIDC IdP is the default (owner decision 3,
[ADR-0032](../adr/0032-install-checks-split-oidc-default.md)). The bundled Keycloak exists only for
companies without one and for the trial profile.

**Client registration (identity team).**

| Item | Value |
|---|---|
| Client type | confidential, authorization code flow with PKCE |
| Redirect URI | `https://<hub.host>/auth/callback` (exact match) |
| Post-logout redirect URI | `https://<hub.host>/` |
| Scopes | `openid profile email groups offline_access` (`offline_access` is needed by the `oidc_refresh` status adapter) |
| Groups claim | a claim (default `groups`) in the ID token or userinfo with the user's group names; nested groups flattened by the IdP |
| Token lifetimes | access token 5–15 min; refresh allowed at least every `session.refreshMinutes` (default 15); refresh tokens revoked when an account is disabled |
| Groups the company creates | platform admins (`idp.adminGroup`), optionally auditors (`idp.auditorGroup`), and one group per team that should be bound in Kumoren |
| Test account | one dedicated account (`idp.status.testPrincipal`) the identity team can disable and re-enable for the disable test ([12-installation.md#1273-idpstatus-disable-test](12-installation.md#1273-idpstatus-disable-test)) |
| Service principals | for autonomous service agents, the company decides whether they are IdP service accounts or Kumoren service principals with a human owner ([05-identity-and-security.md#53-principals](05-identity-and-security.md#53-principals)) |

**Status of accounts (review B01).** Background work starts only after a fresh status check of the
owner in the IdP ([ADR-0022](../adr/0022-background-start-check-and-revocation.md)). The company
picks one adapter:

- `oidc_refresh`: a refresh with the stored offline token fails once the account is disabled.
  This works with most IdPs that revoke refresh tokens on disable. The identity team must confirm
  that behaviour; the disable test proves it.
- `keycloak_admin`: a read-only service account in the IdP's admin API (only if the IdP is Keycloak).
- `http_webhook`: a company bridge (for example in front of a directory) that answers
  `status(iss, sub)` over mTLS. The company writes and runs it; the contract is in chapter 5.
- `none`: background work stays disabled. This is allowed and is shown on the admin screen.

**What Kumoren does not need.** No directory read access (LDAP bind), no SCIM in v1, no write access
to the IdP, no IdP admin rights for the operator. Users are created in Kumoren at first login. They
are de-provisioned through status checks and short sessions, not through a directory sync.

## 11.7 PostgreSQL

**Databases and roles.**

| Database | Owner role | Used by | Contents | Notes |
|---|---|---|---|---|
| hub database (e.g. `kumoren`) | `kumoren_owner` (NOLOGIN) | hub only | schemas `hub` and `oban`: registry, sessions, checkpoints, operations, jobs, quotas, usage, audit, vault ciphertext | only the isolated migration Job assumes ownership; serving `kumoren_hub` is a non-owner without owner membership, DDL, BYPASSRLS or grant option; allow audit INSERT and scoped SELECT only |
| Hindsight database (e.g. `kumoren_memory`) | `kumoren_memory` | Hindsight pod only | memory banks, embeddings (pgvector) | always a **different database** from the hub (`PF-DB-05`); may live on the same cluster |
| Keycloak database (option) | `kumoren_keycloak` | bundled Keycloak only | realm | only with `idp.mode: keycloak` |

PO-DB-01 checks effective inherited and PUBLIC privileges after every migration. As runtime,
try SET ROLE to owner, self-grant, UPDATE, DELETE, TRUNCATE and trigger removal on audit:
all must fail. Keep migration credentials out of serving workloads and their pod templates.

**Requirements on the company's database service.**

1. PostgreSQL 16 or newer, TLS with a certificate trusted through 11.5, `sslmode=verify-full`.
2. Extensions: `pgvector` available in the Hindsight database; `pgcrypto` in the hub database. The
   database team installs extensions if the hub role may not (`PF-DB-02`).
3. A **direct** endpoint to the primary for the leadership connection and `LISTEN`. A
   transaction-mode pooler (PgBouncer and similar) may front the transactional pool only
   (`database.url` vs `database.directUrl`, `PF-DB-04`). Enforce [§4.11.2](04-planes-and-contracts.md#4112-leadership)
   on the dedicated leadership backend in both deployment modes: verify the server idle limits
   and local dispatch lease. TCP keepalives alone cannot fence a suspended process.
4. Connections: use the single pool and headroom calculation in §14.3.6, including direct
   sessions, Hindsight and optional Keycloak. Reject a shared HA server sized only for the hub.
5. Point-in-time recovery: WAL archiving on (`archive_mode`) or a company PITR service, with the
   restore procedure documented for chapter 13 (`PF-DB-07`). The restore-point method depends on
   whether hub and Hindsight databases share one cluster
   ([ADR-0029](../adr/0029-backup-and-restore-topology.md)).
6. HA stand: a synchronous standby or an equivalent that survives a node loss without losing
   committed transactions. On failover the hub reconnects. Leadership is re-acquired with a higher
   epoch ([ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md)).
7. Before taking any epoch fence, enforce nonzero `statement_timeout` and
   `idle_in_transaction_session_timeout` on **every** mutation path, including pooled transactions
   (`SET LOCAL`, verify effective values). Use the budgets in [§4.11](04-planes-and-contracts.md).
   Neither timeout limits a series of short statements on PostgreSQL 16. Require an independent
   total transaction watchdog that survives a frozen client and can terminate the offending
   backend, not merely cancel a query. The database team scopes termination to verified Hub
   transactions (check backend and transaction identity, not a recycled PID); no superuser or
   general signalling grant to the application. Reserve watchdog connections outside the worker
   pool. Verify on failover too. If enforcement is unavailable, block fenced writes; never bypass
   the fence to meet the 30 s dispatch target.

**Hub database boundary.** Gleam decides domain transitions. The Elixir bridge owns
`Ecto.Multi` in one `Repo.transaction` on one checked-out Postgrex connection in the same
process: parameterized SQL, durable outbox and `Oban.insert` commit or abort together.
Only fenced consumers deliver external effects after commit; no network I/O in the Multi.
Oban OSS uses prefix `oban`;
Hindsight never participates. Use transaction-local settings behind a transaction pooler.

**Bundled CloudNativePG (option).** Only with the operator and its CRDs installed by the cluster
team in advance (cluster-admin step A6). The chart contains `Cluster`, `Backup` and
`ScheduledBackup` objects in the namespace only. O8 terminates at a hub backup process independent
of the database being restored. It accepts authenticated cluster-bound backup streams, not
arbitrary keys or S3 requests. Require this integration in the bundled profile (12.7).

## 11.8 Object storage

One S3-compatible bucket (or a prefix in a shared bucket) holds everything the hub stores outside
PostgreSQL. A separate bucket or location for backups is recommended (`backup.target`).

**Prefixes.**

| Prefix | Contents | Written by | Read by |
|---|---|---|---|
| `snapshots/` | workspace and `home` archives ([ADR-0028](../adr/0028-workspace-snapshots-two-archives.md)) | hub from agent stream | trusted hub filter; only a signed filtered view goes to the pod |
| `jobs/<job_id>/` | `logs/`, `artifacts/sha256/<digest>` and `result.json` ([10-models-and-compute.md](10-models-and-compute.md)) | hub from job stream | hub download gate |
| `inputs/` | staged job inputs | hub | hub download gate |
| `uploads/` | web and messenger uploads | hub | hub download gate |
| `skills/` | non-executable skill data | hub | hub download gate |
| `knowledge/` | Git store of governed pages | hub | hub |
| `backup.target/journal/` | archive copies only; never the current head | hub, append only | hub restore |
| `backup.target/` (default `backup/`) | WAL, base backups, Git bundles, configuration, drill reports | hub backup process | hub restore |
| `kumoren-preflight/<run>/` | disposable objects | hub probe | hub probe, cleaned by version ID |

**The hub is the only S3 client.** This includes isolated hub-image processes for probes,
backup, recovery and erasure. No S3 credentials, redirects or pre-signed URLs go to callers,
including the installer, database pods and source-independent readers. The hub issues a scoped
transfer handle for one method and object (default 15 minutes, never past the job deadline).
Bind `job:<job_id>` to principal, purpose and object version. Recheck authority and source ACLs
before the first byte of each GET, range and retry; a handle never overrides revocation. The hub
limits uploads, verifies digests and aborts incomplete multipart writes. Reject outputs above
the store's single-PUT limit if multipart upload is unavailable. No caller can list or delete keys.

**Storage policy.** Use separate identities and workloads. Scope object actions to the named
bucket and object paths, `ListBucket` and `ListBucketVersions` to the bucket with an enforced
prefix condition, and `GetBucketVersioning` to the bucket itself. Repeat for a separate backup
target. Do not mount maintenance credentials in the serving hub or let its service account read
or mount them indirectly; enforce workload and Secret isolation by admission policy or separate
namespaces. Audit each maintenance run and expire its credentials when it ends.

| Hub identity | Maximum permissions | Resource boundary |
|---|---|---|
| Serving | `GetObject`, `PutObject`, `DeleteObject`, `AbortMultipartUpload`, `ListBucket` | installation data prefixes above, excluding backup and probes; ordinary delete creates a marker, never erases history |
| Backup writer | `PutObject`, `AbortMultipartUpload` | fresh keys under `backup.target` only, including journal; no overwrite, read or delete |
| Restore | `ListBucketVersions`, `GetObjectVersion` | read-only, approved source prefixes and backup set; no writes to the source |
| Purge | `ListBucketVersions`, `DeleteObjectVersion` | approved erasure prefixes and exact target keys only; never backup, journal or unrelated tenants; no content read |
| Installation probe | `GetBucketVersioning`, `ListBucket`, `PutObject`, `GetObject`, `DeleteObject`, `AbortMultipartUpload`, `ListBucketVersions`, `GetObjectVersion`, `DeleteObjectVersion` | versioning check per bucket; all other actions only under a unique probe prefix outside live data and retention locks (12.6) |

Restored data is written under the destination hub identity. A drill uses an isolated copy for
purge tests and can write only its own report at the source backup target. Production policies
must pass a separate scope check; a probe credential is not evidence of another role's rights.

**Requirements.**

1. Require versioning for production and pilot (`PF-S3-02`); only a disposable trial can warn
   on disabled versioning. Never claim historical recovery or verified purge for that exception.
2. A lifecycle rule that expires non-current versions after `backup.retention`. The storage team
   applies it. Kumoren reports a mismatch but does not change bucket lifecycle.
3. Server-side encryption by the store is welcome but not relied upon. Vault data is already
   encrypted by envelope keys before it reaches PostgreSQL or the store.
4. Permit O6 only from the appropriate hub workloads. Deny agent and job pods direct access,
   including virtual-host aliases, and exclude the store from all proxy allow-lists (`PO-OBJ-01`).
5. Object lock or WORM mode is optional. If the company uses it for `backup/`, the retention set in
   the store must be at least `backup.retention`.

## 11.9 Egress

**Decision.** The egress proxy is **Smokescreen** (MIT), adopted unchanged with a generated
configuration. This confirms the proposal of [03-components.md](03-components.md) (open item in 3.9).
Smokescreen filters `CONNECT` by host name, refuses private address ranges after resolution, and
identifies the client by its mTLS certificate. The hub issues per-pod client certificates from the
chart's internal CA, valid for the wake or the job.
Expose an HTTP CONNECT listener on loopback only via a supervised tunnel in the existing
container, terminating outer TLS at Smokescreen. Mount the identity only for the tunnel,
not in the shell; verify the proxy name and bind policy to the authenticated pod, never a
forwarded header. Preserve destination TLS. PO-NET-01 requires a permitted connection,
rejects plaintext on I4, missing or expired certificates and spoofed roles, and proves no
fallback when the tunnel or policy lookup fails (including via U5).

**Lists.** Three layers, each one narrowing the previous:

1. `egress.allowList` in values: platform-wide domains, set by the operator after agreement with the
   security team (for example the company package mirror and Git server).
2. Team lists in the UI: a team admin may pick a subset of the platform list for the team's agent
   profiles. Team admins cannot add domains that are not on the platform list.
3. Job lists: the `egress` field of a JobSpec must be a subset of the agent profile's job list
   ([10-models-and-compute.md](10-models-and-compute.md)).

The proxy pulls the effective list per client identity from the hub (I7). A request outside the
list gets `403` from the proxy and an audit row with agent, job, host and time. The agent sees
the denial and can report it. There is no "learning mode" in the company profile.

**What the company network team does.** It allows outbound 443 from the egress proxy pods' source
addresses to the hosts on the platform list, or to its own upstream proxy (U5). It also allows
outbound 443 from the model gateway pods to model endpoints and from the MCP gateway pods to tool
servers. Every other pod's outbound traffic, except DNS and the explicit flows in 11.3, can be denied at the
company firewall. Node pools and NetworkPolicies make the gateway pods' source addresses stable:
either dedicated egress nodes, or an egress gateway feature of the CNI. The cluster team picks one
and writes it into the handover sheet.

**Delivery profiles (§12.10).** Deny undeclared egress for both `standard` and `offline`, including
DNS, direct traffic, proxies and image pulls by nodes. For `standard`, declare online release
sources for installer and node pulls only; this adds no runtime permission. For `offline`, all
sources, model endpoints, mirrors and monitoring stay internal. No telemetry or release checks
against project domains. The cluster and network teams supply scoped flow and denial records
for `PO-OUT-01`; proxy counters alone cannot see direct attempts.

## 11.10 Kubernetes RBAC

**Identities.**

| Identity | Scope | Rights | Created by |
|---|---|---|---|
| installer (human or CI) | namespaces `kumoren`, `kumoren-compute` | built-in `admin` ClusterRole bound by a **RoleBinding** in each namespace | cluster team (A2; for CNPG add only the namespaced verbs in A6) |
| `kumoren-preflight` service account | release namespace | get named external probe Secrets (for S3, only the probe identity) and CA ConfigMap, get/patch the precreated check report only (12.6) | cluster team (A2b) |
| `kumoren-hub` service account | `kumoren` | Role: `pods`, `persistentvolumeclaims`, `configmaps`, `services`, `events` — create, get, list, watch, delete; `pods/log` get | chart |
| `kumoren-hub` service account | `kumoren-compute` | Role: `jobs.batch`, `pods`, `configmaps` (CA copy) — create, get, list, watch, delete; `pods/log` get; `secrets` (job grants) create only, owner-reference cleanup | chart |
| model gateway, MCP gateway, egress proxy, web, Hindsight | `kumoren` | no Kubernetes API rights; `automountServiceAccountToken: false` | chart |
| agent pods, job pods | own namespace | none; `automountServiceAccountToken: false` | hub |
| cluster administrator | cluster | everything in the cluster-admin step (A1–A9) | company |

Grant `create` for per-pod bootstrap Secrets, with owner-reference cleanup. Restrict their type,
owner and permitted mounts by admission policy. No Secret list/watch: Kubernetes RBAC does not
filter Secrets by label. Isolate the probe, backup, restore and purge service accounts from
serving workloads; deny impersonation and creation of pods using those identities or their
Secrets by the serving account. Project only the matching credential into each hub workload.

**The cluster-scoped limitation (review B12).** A namespace `Role` can only grant rights on
namespaced resources. `StorageClass` and `RuntimeClass` are cluster-scoped objects. Neither the
installer nor the hub service account can `get` or `list` them, so Kumoren cannot check by reading
them that a class exists or works. The consequences are binding:

1. The cluster team tells the operator the names: `storage.className`, `runtime.runtimeClassName`,
   `compute.runtimeClassName` (cluster-admin steps A4 and A5). They are values, not discovery
   results.
2. Postflight verifies them by **using** them. `PO-STOR-01` creates a probe PVC with the given class
   and a probe pod that writes and reads. `PO-RTC-01` starts a probe pod with each given
   RuntimeClass and runs a sandbox self-test. A wrong name fails within 120 s with the class name
   in the message.
3. Nothing in the chart, the CLI or the hub calls a cluster-scoped list or get. A unit test fails
   the build if code requests `storageclasses`, `runtimeclasses`, `nodes`, `namespaces`,
   `customresourcedefinitions` or `clusterroles`.
4. The same applies to CRDs. With `database.mode: cloudnativepg`, preflight checks API discovery
   for `postgresql.cnpg.io/v1`, which any authenticated identity may read, and runs a server-side
   dry run in the namespace. It never lists CRDs.
5. `PriorityClass` objects are not used in v1, because creating or reading them is also
   cluster-scoped. Agent pods and job pods use the namespace default.
6. Node selection for compute (GPU pools) uses labels and tolerations given in values. The hub does
   not list nodes to find them. `PO-GPU-01` proves the selection with a probe job.

The full list of cluster-scoped prerequisites is the cluster-admin step in chapter 12. The test that
proves the install works without cluster-admin is
[12-installation.md#1214-test-on-a-clean-namespace-without-cluster-admin](12-installation.md#1214-test-on-a-clean-namespace-without-cluster-admin).

**Pod Security.** Both namespaces are labelled `pod-security.kubernetes.io/enforce: restricted` by
the cluster team (A1). Every Kumoren pod passes it: non-root, no privilege escalation, capabilities
dropped, seccomp `RuntimeDefault`. Bundled Keycloak and CloudNativePG pods pass it too.

## 11.11 Secrets, keys and service accounts outside Kubernetes

| Item | Owner | Where it lives | Kumoren sees |
|---|---|---|---|
| IdP client secret | identity team issues, operator stores | `Secret` named in `idp.clientSecretRef` | hub only |
| Database passwords | database team | `Secret`s named in values | separate serving, isolated migration Job, Hindsight and Keycloak credentials |
| S3 identities | storage team | separate references in `objectStore` (12.5); no shared key | corresponding hub workload only (11.8) |
| KMS key (KEK) | security team | company KMS; the hub gets wrap and unwrap only | data keys, wrapped |
| Model provider keys | endpoint owner, entered by operator | model gateway secret | model gateway only |
| Mattermost bot token | messenger admin | `channels.mattermost.botTokenSecret`, moved into the vault at first start | hub |
| Tool credentials (per user, per team) | users and team admins in the UI | vault in PostgreSQL, envelope-encrypted | MCP gateway, per call |
| Image pull secret | registry owner | `global.imagePullSecrets` | kubelet |

Companies that use an external secret operator may create these `Secret`s from their own store.
The chart only references them by name. Rotation of each item is a runbook in chapter 13.

## 11.12 Responsibilities (RACI)

R = responsible (does the work), A = accountable (one per row, signs off), C = consulted,
I = informed. "Operator" is the Kumoren operator. "Security" is the company security team. "Pilot
lead" appears only where a decision changes users' work.

| # | Activity | Network | Identity | Database | Storage | Cluster | Security | Operator | Team admins | Messenger admin |
|---|---|---|---|---|---|---|---|---|---| --- |
| 1 | Public name `hub.host`, ingress certificate | R | — | — | — | C | C | A | I | — |
| 2 | Firewall rules N1–N4, O1–O11, U1–U7 | R, A | — | C | C | C | C | C | — | — |
| 3 | Stable source addresses of gateway and proxy pods | C | — | — | — | R, A | I | C | — | — |
| 4 | CA bundle content | I | C | C | C | — | R, A | C | — | — |
| 5 | CA bundle ConfigMap in the namespace, rotation restart | — | — | — | — | — | C | R, A | I | — |
| 6 | OIDC client registration, groups claim, lifetimes | — | R, A | — | — | — | C | C | — | — |
| 7 | Admin, auditor and team groups and their members | — | R | — | — | — | C | A | C | — |
| 8 | Choice and operation of the `IdpStatus` adapter, disable test account | — | R | — | — | — | C | A | I | — |
| 9 | Company status bridge (`http_webhook`), if chosen | — | R, A | — | — | — | C | C | — | — |
| 10 | Databases, roles, extensions, TLS, connection limits | C | — | R, A | — | — | C | C | — | — |
| 11 | PITR, WAL archiving, database restore | — | — | R, A | C | — | I | C | — | — |
| 12 | Bucket, versioning, lifecycle, scoped identities | — | — | — | R, A | — | C | C | — | — |
| 13 | KMS key, wrap/unwrap grant | — | — | — | — | — | R, A | C | — | — |
| 14 | Namespaces, RoleBindings, ResourceQuota, Pod Security labels (A1–A3) | — | — | — | — | R, A | C | C | — | — |
| 15 | StorageClass and RuntimeClass names, GPU nodes (A4, A5, A8) | — | — | — | C | R, A | C | I | — | — |
| 16 | CloudNativePG operator and CRDs (A6), if bundled database | — | — | C | — | R, A | — | C | — | — |
| 17 | Ingress controller, CNI with NetworkPolicy (A7) | C | — | — | — | R, A | — | I | — | — |
| 18 | Platform egress allow-list | C | — | — | — | — | A | R | C | — |
| 19 | Team egress subsets, job egress lists | — | — | — | — | — | I | C | R, A | — |
| 20 | Model endpoint registration, prices, keys | C | — | — | — | — | C | R, A | I | — |
| 21 | Model endpoints allowed per team (no default model; teams choose) | — | — | — | — | — | C | C | R, A | — |
| 22 | Quotas per team and pool | — | — | — | — | — | — | R, A | C | — |
| 23 | Helm values, preflight, install, postflight, waivers | I | I | I | I | C | C | R, A | — | — |
| 24 | Upgrade, rollback, restore drill | I | — | C | C | C | I | R, A | I | — |
| 25 | Audit export to SIEM, break-glass approvals | — | — | — | — | — | R, A | C | — | — |
| 26 | Monitoring: OTLP collector, alerts routing | C | — | — | — | C | I | R, A | — | — |
| 27 | Mattermost bot account and webhook registration | C | — | — | — | — | C | A | I | R |
| 28 | Incident: a company dependency is down (IdP, DB, S3, KMS) | C | R | R | R | C | I | A | I | — |

Row 21 follows owner decision 7: Kumoren ships **no default model**. The operator registers
endpoints (row 20). Team admins decide which ones their teams may use, and each user picks a model
explicitly ([10-models-and-compute.md](10-models-and-compute.md)). No company team "assigns" a
default on users' behalf.

Row 27 uses the messenger admin of the company. Where that person sits in another team, they are
responsible (R). The operator stays accountable for the binding being correct.

Row 28 gives the operator accountability for the Kumoren side of an incident: users are informed,
background work is deferred or disabled, and the runbook in chapter 13 is followed. The team owning
the failed dependency is responsible for restoring it.

## 11.13 Handover sheet

Before preflight, the operator fills one handover sheet (a YAML file next to the values, checked
into the company's configuration repository). Each field has an owner from 11.12 and a date.
`kumoren preflight --handover handover.yaml` refuses to start when a required install field is
empty. Record evidence sources and owners here, not future results: CNI capacity is evaluated
at sign-off (§14.3.3), and the monitoring and egress reports are collected during postflight.

| Field | Example | Owner |
|---|---|---|
| `hub.host`, ingress class, TLS secret | `kumoren.example.internal` | network, cluster |
| Pod network ranges, gateway egress method | `10.40.0.0/16`, dedicated egress nodes | cluster |
| CNI/IPAM capacity evidence (§14.3.3) | dated allocation report by pool and failure domain, expiry and terminating headroom | cluster |
| Gateway and proxy source addresses as seen by the firewall | `10.8.3.10–10.8.3.12` | cluster, network |
| CA bundle ConfigMap and its fingerprint list | `company-ca`, two roots | security |
| IdP issuer, client id, admin group, auditor group, test principal, adapter | `https://id.example.internal/realms/main` | identity |
| Database endpoints (pooler, direct), database names, PITR confirmation | `pg-rw.example.internal:5432` | database |
| Bucket, endpoint, path style, versioning, lifecycle retention, backup location, role and prefix mappings | `kumoren-prod`, `backup.example.internal` | storage |
| KMS endpoint and key id | `kms.example.internal`, `kumoren-kek` | security |
| StorageClass, RuntimeClasses, GPU node labels | `fast-ssd`, `gvisor` | cluster |
| Platform egress allow-list | package mirror, Git server | security, operator |
| Model endpoints to register (may be empty) | `internal-vllm` | operator |
| OTLP collector, SIEM target | `otel.example.internal:4317` | monitoring, security |
| Scrape evidence for N5 (§12.7) | monitoring team supplies run-bound collector results, not monitoring admin credentials | monitoring |
| Mattermost URL and bot account | `chat.example.internal` | operator (evidence from messenger admin) |
| Retention values (`audit.retention`, `backup.retention`) | set by policy, not by Kumoren | security, operator |
| Recovery authority | independent service, trust pins, genesis receipt and identity bindings (§13.6.6) | security |

## 11.14 Failure of company dependencies

What users see and what Kumoren does when a Z7 dependency fails. Error codes are those of
[04-planes-and-contracts.md#49-error-catalogue](04-planes-and-contracts.md#49-error-catalogue).

| Dependency down | Effect | Kumoren behaviour | Who restores |
|---|---|---|---|
| IdP | no new logins; refresh fails | running browser sessions end at their next refresh; background starts are deferred up to `background.idpDeferMax`, then cancelled ([ADR-0022](../adr/0022-background-start-check-and-revocation.md)) | identity team |
| PostgreSQL | hub cannot write | hub stops admitting turns (`503`), standby cannot take over; agent pods finish the current model call, then wait; no state is written elsewhere | database team |
| Object store | snapshots and artifacts cannot be written | agents keep running but cannot sleep (snapshot required); jobs finish but artifacts upload with retries; admin screen shows `save_failed` past the retry window ([06-hermes-lifecycle.md](06-hermes-lifecycle.md)) | storage team |
| KMS | vault cannot unwrap | new tool calls needing credentials fail with `credential_unavailable`; model calls and chat continue | security team |
| DNS | names do not resolve | gateways and proxy fail per request; the hub reports the failing host on the admin screen | cluster or network team |
| Model endpoint | gateway gets errors or timeouts | endpoint marked `degraded` or `unreachable` by probes; turns fail with a clear error; **no silent fallback** to another model ([10-models-and-compute.md](10-models-and-compute.md)) | endpoint owner |
| Egress upstream proxy | allowed hosts unreachable | tool calls through the proxy fail; nothing else is affected | network team |

## 11.15 Acceptance

1. The ports matrix in 11.3 matches the chart: a test renders the chart with default values and
   compares every NetworkPolicy rule with the matrix rows (source labels, destination, port). An
   extra or missing rule fails the build.
2. On the minimal stand, postflight proves §11.3.5 using the checks named per row with probe pods. The
   report lists each attempted path and its result.
3. With a company CA that is not in public stores, preflight `PF-CA-01` passes only after the bundle
   is set. A tool in the `terminal` container (`curl`, `pip`, `git`) reaches an allowed internal
   host through the egress proxy without extra flags on a personal agent. A team agent cannot
   invoke the shell. On the target CNI revoke access with an existing gateway connection open:
   the next request is denied server-side, with zero protected bytes or upstream actions.
4. No configuration value disables TLS verification in the company profile; a values file trying
   to do so is rejected by the schema.
5. The install and postflight succeed in a clean namespace where the installer has only the
   namespaced `admin` role. Audit logs of the API server show no request by Kumoren identities to
   `storageclasses`, `runtimeclasses`, `nodes` or `customresourcedefinitions`.
6. A wrong `storage.className` or `runtime.runtimeClassName` fails postflight with a message that
   names the class, within the check timeout.
7. Agent and job pods have no S3 credentials, no database credentials and no provider keys. A scan
   of their environment and mounted files finds none. Direct and proxied S3 paths fail; hub
   handles cannot list, delete, change method or address another key. The serving identity cannot
   list, read or delete historical versions. Probe the role boundaries of 11.8 independently.
8. A protected input, workspace snapshot, artifact or log read through the hub with a
   `job:<job_id>` identity succeeds only for the bound object version, purpose and principal; the
   same identity against another object or after revocation receives zero bytes. A direct S3 URL
   for protected content is refused.
9. A request from an agent pod to a host outside the allow-list returns `403` from the proxy and
   creates one audit row. A host on the list whose name resolves to a private address not in
   `egress.internalHosts` is refused.
10. The handover sheet has one owner per required field. Preflight refuses to start with an empty
    required field.
11. Each failure in 11.14 is exercised once on the minimal stand (chapter 16), and the observed
    behaviour matches the table.

## 11.16 Open questions

| Question | Owner | Needed by |
|---|---|---|
| Default ports: confirm the chart defaults of 11.3 against the company's standard port ranges | network team with operator | before the first install |
| Whether the company status bridge (`http_webhook`) is needed, or `oidc_refresh` passes the disable test with the company IdP | identity team | before enabling background work |
| Stable source addresses for gateways: dedicated egress nodes vs CNI egress gateway | cluster team | before firewall rules are filed |

The default model endpoint for the pilot is **not** an open question. Owner decision 7 settles it:
there is no default model ([ADR-0030](../adr/0030-model-endpoints-gateway-no-default.md)).

## 11.17 Decision records

- [ADR-0011: Install by Helm without an operator](../adr/0011-install-helm-without-operator.md) — namespace-scoped core, no CRDs.
- [ADR-0022: Background start check and revocation](../adr/0022-background-start-check-and-revocation.md) — `IdpStatus` adapters.
- [ADR-0026: Hub leadership, sessions and epoch](../adr/0026-hub-leadership-sessions-epoch.md) — direct database endpoint.
- [ADR-0029: Backup and restore topology](../adr/0029-backup-and-restore-topology.md) — PITR and restore point across databases.
- [ADR-0030: Model endpoints, mandatory gateway, no default model](../adr/0030-model-endpoints-gateway-no-default.md) — gateway-only egress to model endpoints.
- [ADR-0032: Install checks split, OIDC default](../adr/0032-install-checks-split-oidc-default.md) — external vs in-cluster checks (B12).
