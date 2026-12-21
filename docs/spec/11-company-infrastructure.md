# 11. Company infrastructure

Company prerequisites and owners (B12). Checks: [chapter 12](12-installation.md#126-preflight-external-before-install).

## 11.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table). Company infrastructure is zone Z7; upstreams are Z6.

## 11.2 Principles

- Every network path is in §11.3; others are blocked by NetworkPolicy or the egress proxy.
- Only the hub uses application databases. Nothing dials into agent or job pods.
- Models via the model gateway, MCP via the MCP gateway, other HTTP via the egress proxy.
- The company CA bundle is added to every trust store; TLS verification is never off.
- Namespace-scoped rights only; cluster-scoped needs the cluster-admin step.
- Names come from values and are proven by probes, never discovered by listing.
- Exactly one accountable owner per prerequisite.

## 11.3 Ports and permissions matrix

Chart defaults; NetworkPolicies follow values.

### 11.3.1 Inbound to the Kumoren namespace

- N1–N4: ingress 443 → hub `web` 8080 (UI, SSE, `/api/v1`, `/auth/callback`, `/hooks/mattermost/*`, signed `/hooks/tasks/*`).
- N5 metrics 9090; N6 kubelet probes (`agent` uses `exec`); N7 bundled Keycloak 443 → 8443.
- No inbound path to agent or job pods, Runtime API, gateways or Hindsight.

### 11.3.2 Inside the Kumoren namespaces

- I1, I10: agent and job pods → hub `runtime` 8443 (leader).
- I2, I11: → model gateway 4000. I3: agent → MCP gateway 8090.
- I4: agent and job pods → egress proxy 4750, `CONNECT` over mTLS.
- I5–I7, I9: gateways, proxy and hub peers → hub `internal` 8444, mTLS.
- Agents are denied `web` admin and `internal` ports (`PO-NET-01`).

### 11.3.3 Outbound from the Kumoren namespaces to company infrastructure (Z7)

- O1 hub → PostgreSQL (pooler allowed); O2 direct primary for leadership and `LISTEN`; O3 Hindsight database.
- O4 OIDC IdP; O5 `IdpStatus` adapter API; O6a independent deny authority (§13.6.6).
- O6 hub → S3; O7 agent and job pods → S3 denied; O8 CNPG backup → hub backup listener.
- O9 KMS; O10 OTLP; O11 SIEM; O12 DNS; O13 namespaced Kubernetes API.

### 11.3.4 Outbound to upstreams (Z6)

- U1 model gateway → endpoints; U2 MCP gateway → tools; U3 hub → Mattermost; U4 proxy → allow-list; U5 upstream proxy; U6, U7 registry.

### 11.3.5 Paths that must be refused

- Agent and job pods → object store, PostgreSQL, model endpoints, hub admin or internal ports, unlisted hosts, other agents: refused (`PO-NET-01`, `PO-OBJ-01`, `PO-OUT-01`).
- `terminal` → Kubernetes API: refused, no token (`PO-POD-01`). No project telemetry (`PO-OUT-01`).

## 11.4 DNS

- Company provides `hub.host` and in-namespace resolution of all external hosts; virtual-host S3 needs a wildcard, else `objectStore.pathStyle: true`.
- Preflight resolves inside the namespace (`PF-DNS-01`). The proxy refuses private addresses unless in `egress.internalHosts`. TTLs are respected.

## 11.5 TLS and the CA bundle

- ConfigMap `global.caBundle.configMap`, key `ca.crt`; security owns content, operator installs it.
- The bundle is added to, never replaces, the system store of every component and pod; Postgrex uses `sslmode=verify-full`.
- No `insecureSkipVerify`; plaintext only via `allow_plaintext`. The proxy never intercepts TLS.
- Rotation: bundle hash in the pod template, digest verified, stale pods recreated.
- `PF-CA-01` names failing hosts.

## 11.6 Identity provider (OIDC)

- Company IdP by default ([ADR-0032](../adr/0032-install-checks-split-oidc-default.md)); bundled Keycloak otherwise.
- Confidential client, code flow with PKCE, exact redirect `https://<hub.host>/auth/callback`, scopes `openid profile email groups offline_access`, groups claim, access tokens 5–15 min, refresh every `session.refreshMinutes` (15).
- Groups `idp.adminGroup`, `idp.auditorGroup`, team groups; test principal `idp.status.testPrincipal`.
- `IdpStatus` adapter: `oidc_refresh`, `keycloak_admin`, `http_webhook` (mTLS) or `none` (background disabled).

## 11.7 PostgreSQL

- Hub database (schemas `hub`, `oban`), owner `kumoren_owner` NOLOGIN; serving `kumoren_hub` has no DDL, ownership or BYPASSRLS; audit INSERT only. Hindsight uses a different database (`PF-DB-05`).
- `PO-DB-01` proves the serving role cannot alter audit.
- PostgreSQL 16+, verified TLS, `pgvector`, `pgcrypto`, PITR (`PF-DB-07`), synchronous HA.
- Leadership uses a direct endpoint, never a transaction pooler (`PF-DB-04`).
- Statement, idle-transaction timeouts and a watchdog are enforced, else fenced writes block.
- The Elixir bridge owns one `Repo.transaction` per change ([§18.3.2](18-repositories.md#1832-kumoren-hub--control-plane)).

## 11.8 Object storage

- Prefixes `snapshots/`, `jobs/`, `inputs/`, `uploads/`, `skills/`, `knowledge/`; backups in `backup.target`.
- The hub is the only S3 client; callers get exact-object, one-method handles (15 min, within the job deadline), rechecked before each read; no listing, deletion or pre-signed URLs.
- Separate serving, backup writer, restore, purge and probe identities with least privilege.
- Versioning required outside trials (`PF-S3-02`); lifecycle by the storage team.

## 11.9 Egress

- Smokescreen, mTLS client identity per pod; no fallback on failure.
- Lists narrow: `egress.allowList` → team subsets → job `egress`. Denials return `403` and are audited.
- Delivery profiles deny undeclared egress ([§12.10](12-installation.md)).

## 11.10 Kubernetes RBAC

- Installer: namespaced `admin` via RoleBinding. Hub: namespaced Roles. Other pods: no API token.
- Secrets create-only, no list or watch.
- Kumoren never lists cluster-scoped objects; class names come from values and are proven by `PO-STOR-01`, `PO-RTC-01` within 120 s.
- Pod Security `restricted`.

## 11.11 Secrets, keys and service accounts outside Kubernetes

- Referenced by name; KMS KEK is wrap/unwrap only; provider keys stay in the gateway.

## 11.12 Responsibilities (RACI)

- One "A" per row across network, identity, database, storage, cluster, security, operator, team admins and messenger admin.

## 11.13 Handover sheet

- `kumoren preflight --handover handover.yaml` refuses empty required fields; each has an owner.

## 11.14 Failure of company dependencies

- IdP: background starts deferred up to `background.idpDeferMax`. PostgreSQL: `503`. Object store: agents cannot sleep. KMS: `credential_unavailable`. Model endpoint: no fallback.

## 11.15 Acceptance

1. Rendered NetworkPolicies match §11.3.
2. Postflight proves every §11.3.5 denial.
3. `PF-CA-01` passes only with the bundle.
4. Values disabling TLS are rejected.
5. Install works with namespaced `admin` only.
6. Wrong class names fail postflight.
7. Pods hold no S3, database or provider credentials.
8. Unlisted hosts get `403` and one audit row.
9. Empty handover fields block preflight.
10. §11.14 failures behave as listed.

## 11.16 Open questions

- Port ranges; status bridge need; egress address method (egress nodes or CNI).

## 11.17 Decision records

- [ADR-0011](../adr/0011-install-helm-without-operator.md), [ADR-0022](../adr/0022-background-start-check-and-revocation.md), [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md), [ADR-0029](../adr/0029-backup-and-restore-topology.md), [ADR-0030](../adr/0030-model-endpoints-gateway-no-default.md), [ADR-0032](../adr/0032-install-checks-split-oidc-default.md).
