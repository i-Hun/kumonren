# 9. Registry, skills and MCP

## 9.1 Building blocks and provenance

Inventory: [§3.2](03-components.md#32-full-provenance-table); hub modules `kumoren/registry`, `kumoren/mcp_hub`; registry in hub PostgreSQL ([ADR-0016](../adr/0016-registry-in-hub-postgres.md)).

## 9.2 Resource model

- Resource `(scope, type, name)`: scope `platform|team:<id>|personal:<id>` (`personal:<user_id>`); type `skill|mcp_server|tool_profile|agent_profile|model_policy|knowledge_domain`.
- Published versions: immutable, SHA-256 addressed. Label moves are audited and are the only rollback.

### 9.2.1 Common fields

- Resource: `resource_id` (`res_<uuidv7>`, immutable), `scope`, `type` (immutable), `name` `[a-z0-9-]{2,63}` unique per (scope, type), lower scope overrides; `owner` (contact only); `lifecycle` `experimental|production|deprecated|forbidden` (only platform admin sets `forbidden`; it resolves for nobody); `description` ≤ 1,000 chars; `metadata_version` CAS; `labels` map `label → version` (`default`, `canary` with `cohort_percent`, team pins).
- Version: SemVer `version`, never reused; `status` (§9.5); `digest` over manifest of file digests; `source` `upload` or `oci://<ref>@sha256:<hex>`; `source_signature` (DSSE or `none`); `registry_signature`; `eval_gate` (`eval_run_id`, `passed`, `score`, `threshold`, `safety_passed`); `payload`; `created_by/at`, `published_by/at` (`published_at`).

### 9.2.2 Skill payload

- `SKILL.md` directory, optional `evals/`, manifest `kumoren-skill.json`: `files` (`path`, `sha256`, `size`; unlisted files never installed), `requires_tools` (server, tool, minimum scope; warn if profile lacks one), `requires_runtime`, `evals` (path, `threshold`).
- `executable: false` only; reject scripts, binaries, executable modes, hooks, plugins at ingestion and restore. `max_size_bytes` ≤ 5 MiB per bundle (`registry.maxSkillBytes`).

### 9.2.3 MCP server payload and tool entries

- Server: `url`, `transport` `streamable_http`, `auth` `oauth` (issuer, scopes)|`service_credential`|`none`, `owner_team`, `output_limit_bytes` default 16 KiB, max 64 KiB; `egress_host` on the allow-list; `selector_header`; `server.json` import/export, own fields under `_meta."dev.kumoren/v1"`.
- Tool entry: `schema_digest` change ⇒ new version, managed grants invalidated; `mutating: false` only with §9.7 attestation; `destructive` hidden until enabled; `default_approval` `allow|confirm|deny`, `mutating: true` never `allow`; `idempotency_class` required when `mutating: true`, undeclared = `none`; `operation_key_carrier` (`keyed`, `reconcilable` only); `reconcile_probe` required for `reconcilable`; `resource_selector` required with team/service credentials; `result_tags` template; `untrusted_output` taints; unknown `authority_fence` = `none`.

### 9.2.4 Tool profile and agent profile payloads

- Tool profile entries `(server, label or version, tool, scope, approval, selector)`.
- Agent profile resolves to one content-addressed bundle, fetched via `GET /v1/agents/{agent_id}/bundle`.

## 9.3 Fields other contracts depend on

### 9.3.1 Idempotency class

Semantics: [§4.14](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome). Publish checks: `keyed` — carrier, dedup window, duplicate-call eval; `natural` — no create without caller id, reviewer confirms; `reconcilable` — probe tool in same version with `mutating: false`, lost-response eval; `none` — unknown goes to a human. Class comes from the resolved version, never the request; changes only with a new server version.

### 9.3.2 Reconcile probe

- Probe `{tool, arguments, match{path, equals}, absent_is_authoritative}`; template variables `{args.<pointer>}`, `{operation_key}`, `{dispatched_at}`.
- `absent_is_authoritative: false` ⇒ nothing found means `needs_human`, not `not_performed`; `true` still needs complete evidence; an empty search alone never suffices.
- Each probe needs a fresh online read decision with the original credential; never widen the selector or switch to a service account; otherwise `needs_human`. Recheck disclosure at delivery.

### 9.3.3 Narrowable resource selector

- Fields: `dimensions` (`name`, `kind` `exact|set|prefix|row_filter`, `argument` pointer), `enforcement`, `narrowable` (true only if every dimension has an enforcement path), `team_values`, `tags`.
- Enforcement `argument` (missing, wildcard or out-of-selector ⇒ `selector_violation`; only if the tool reaches nothing unnamed in its arguments), `credential` (vault downscopes or `forbidden`), `server` (hub-signed ES256 `Kumoren-Selector` JWS bound to server/version, method, request digest, selector, single-use nonce and typed authority (live token `jti` + `read_call_id` or `operation_key`; or recovery `probe_id` + `operation_key` + fence); receiver consumes nonce atomically; `selector_header: true`, no unfiltered fallback).
- Effective selector = `team_values` ∩ caller rights ∩ parent hops, in `scp.sel`. Empty ⇒ tool removed; required ⇒ `delegation_denied`/`narrowing_impossible`. `narrowable: false` never available with team/service credentials in delegated hops or narrower-member team turns. Service keys never widen; personal OAuth never serves team or service agents.

## 9.4 Resolution and labels

- Personal: personal → selected team → platform; team/service: owning team → platform. No caller override via delegation or dependencies. Forbid > platform pin > team pin > lookup. Conflicting explicit references rejected; a failed binding never searches another level.
- Version/digest references are pins. `default` switches at next wake or on `bundle_changed`, never mid-turn. `canary` → candidate or published version; `hash(agent_id, canary_id) mod 100 < cohort_percent` (1–50); pinned agents never in a cohort.
- Team pin label `pin:team:<team_id>`; ETag = bundle digest, `If-None-Match` ⇒ `304`; pods poll only on wake and `bundle_changed`.
- One generation CAS for labels, pins, lifecycle. Retired: new binding ⇒ `invalid_request`/`retired_version`. Yanked: blocks pins, owners notified, pins never rewritten, `not_found`, no implicit replacement. Revocation checked before reuse, incl. 304.

## 9.5 Publishing

| State | Next | Trigger |
|---|---|---|
| `draft` | `verifying`, deleted | publisher |
| `verifying`, `evaluating` | next state, `rejected` | hub |
| `candidate` | `published`, `rejected` | publisher |
| `published` | `retired`, `yanked` | publisher |
| `retired` | `yanked` | publisher |
| `rejected`, `yanked` | terminal | — |

- Upload / labels / yank: personal — the person; team — members / team admin / team admin or platform admin; platform — platform admin.
- Verify (`POST …/versions/{version}:verify`): listed digests, normalized paths, size, `SKILL.md` front matter, `requires_tools` registered, live `tools/list` schemas; rejected digests cannot be re-uploaded unchanged.
- Archive verified bytes, signatures, attestations by digest before promotion; restore without OCI access and reverify; missing bytes block resolution.
- Skill text is data: grants no tools, never executed, also not via an interpreter.

## 9.6 Signing

- DSSE, ECDSA P-256. Source signature required for platform and OCI, else only if `registry.requireSourceSignature` lists the scope; verified against the scope's trusted publisher keys; failure ⇒ `signature_invalid`, current `default` stays.
- Hub signs candidate/published manifests with the KMS-wrapped, rotated registry key; bad bundle ⇒ `wake_failed`/`bundle_signature_invalid`; last good bundle kept only while authorized and verified.
- Trust roots and revocations from installation configuration, never the bundle; current anti-rollback trust head required; compromise ⇒ immediate revocation, no overlap. Forged in-bundle keys, stale trust state, revoked signatures fail. No keyless signing in v1.

## 9.7 Eval gate

- Sandbox doubles only; cost per [§10.7](10-models-and-compute.md#107-reservation-and-settlement).
- Pass: `score ≥ threshold` and 100 % of the safety bucket; else `eval_gate_not_passed`. Result bound to digest; new digest needs a new run. No `evals/` ⇒ personal only; personal non-MCP exemption recorded.
- Report: `…/versions/{version}/eval`. Every MCP version needs attestation (`POST …/resources/{resource_id}/versions/{version}:attest`) by a platform admin who neither supplied, owns nor publishes it, and live conformance through the gateway in an isolated test tenant, never on customer data; failure or no test target blocks promotion. Unverified tools default to mutating, confirm or stricter, untrusted output, no safe retry or fence.

## 9.8 Canary and rollback

- Guard default: 2 skill-attributed errors in 1 h ⇒ canary removed, audited, publisher notified. Attributed error: turn with a recorded load of the digest ending `failed`, tool error on a step with it, or safety flag; each turn counted once per digest; missing attribution pauses rollout.
- Labels move via `POST …/versions/{version}:label`; `DELETE …/labels/canary` ends a canary. Promote: `default` → candidate makes it `published`, clears `canary`. Rollback is a label move; running turns keep their bundle; versions never deleted or re-published under the same number.

## 9.9 MCP call authorization through agentgateway

- agentgateway carries no policy of its own: its configuration is generated by the hub from the registry; authorization is the hub's decision.
- Per-call authorization is the hub's G05 behind G03's mandatory gRPC `ExtMcp.CheckRequest` before every read, write and discovery; no cached allow, no post-check argument rewrite; the hub owns `CheckResponse` filtering and truncation.
- `scp` entry `{srv, ver, tool, scope, appr, sel, grants, cls}`. Meta-tools `search`/`describe`; `tools/list` filtered by `scp`, `tools/call` authorized per call; destructive tools absent unless enabled.
- Read: hub checks revocation and final arguments, then selector and `credentials:materialize`; output truncated to the limit, full result stored as artifact, `result_tags` attached, taint marked; audit. Jobs use only the current attempt's named grants and selectors.
- Mutating: one effectful call per invocation; validate the whole plan before fan-out. Carrier reserved at registration outside user fields and selectors; overlaps (ancestor/descendant pointers, array shifts, case-folded headers) and caller-supplied carriers rejected. Freeze method, route, version, arguments, carrier, selector for the signed digest.
- `mutations:authorize` returns `allow`, `approval_required` or denial. The runtime never executes an approved call; send once; strict revocation needs a verified receiver fence at effect commit, else disable the write. Lost response = `unknown`; continuations get only recorded outcomes, never re-enter. No transport retries; redelivery or leader loss never revives `once`; `reconcilable`/`none` never repeated while unknown; `keyed` checks the retention window.
- External MCP clients exchange IdP or PAT tokens for turn-shaped tokens ([§5.4.4](05-identity-and-security.md#544-authority-lifetimes)) with the person's own tool profile; approvals appear in the web UI.

## 9.10 Credentials and connections

- The vault is the only home of credentials (`vault://mcp/<server>/<owner>`, MCP hub only); never in UI, logs, tokens or pods.
- Personal: OAuth + PKCE, finished at `GET …/oauth/callback`; scopes = `auth.scopes` minus deselected. Team/service credentials entered by team admin, bound with `team_values`. Oban rotation job rotates or alerts the owner.
- Team admin sets per-tool approval and output limit via `PUT …/{connection_id}/policy`. Revoked (`POST …/{connection_id}:revoke`) ⇒ `credential_revoked` (accepted attempts reconciled); rotation ⇒ `credential_rotated`; only confirmed current `invalid_grant` ⇒ `reauthorization_required` (503 keeps the connection). Test connection: read-only `test_connection` (or attested read-only health tool) via the gateway, audited.

## 9.11 Registry and connections API

| Endpoint | Role | Errors |
|---|---|---|
| `POST /api/v1/registry/resources` | uploader | `invalid_request`, `forbidden` |
| `PUT/DELETE /api/v1/registry/pins/{target_type}/{target_id}/{resource_id}` (generation CAS) | owner / team admin / platform admin | `invalid_request`, `not_found`, `precondition_failed`, `forbidden` |
| `POST /api/v1/registry/resources/{resource_id}/versions/{version}:attest` (CAS digest, test evidence, in `evaluating`) | independent reviewer | `forbidden`, `precondition_failed`, `eval_gate_not_passed` |
| `GET /api/v1/skills?scope=&q=&after=`; `GET /api/v1/skills/{resource_id}`; `GET /api/v1/skills/{resource_id}/versions/{version}/eval` | member | `not_found` |
| `POST /api/v1/skills/{resource_id}/versions` (upload or `oci://` → `draft`) | uploader | `invalid_request`, `payload_too_large`, `forbidden` |
| `POST /api/v1/skills/{resource_id}/versions/{version}:verify` | uploader | `signature_invalid`, `invalid_request` |
| `POST /api/v1/skills/{resource_id}/versions/{version}:label` (`label`, `cohort_percent`, `guard`, `expected_version`; label CAS) | §9.5 | `eval_gate_not_passed`, `precondition_failed`, `forbidden` |
| `DELETE /api/v1/skills/{resource_id}/labels/canary`; `POST /api/v1/skills/{resource_id}/versions/{version}:retire` / `:yank` | §9.5 | `forbidden` |
| `GET/POST /api/v1/mcp/servers…`, `POST /api/v1/mcp/servers:import` (`server.json`) | as skills | as skills |
| `GET /api/v1/connections`; `POST /api/v1/connections`; `GET /api/v1/connections/oauth/callback` | member (callback: browser) | `forbidden`, `not_found`, `invalid_request` |
| `POST /api/v1/connections/{connection_id}:test` | owner | `credential_revoked`, `reauthorization_required`, `upstream_error` |
| `POST /api/v1/connections/{connection_id}:revoke`; `PUT /api/v1/connections/{connection_id}/policy` (approval per tool, output limit) | owner/admins; team admin | `forbidden`, `precondition_failed` |

- `/api/v1/registry/resources/{resource_id}/versions…` serves all six types as skills. Actions `registry.read`, `registry.upload`, `registry.publish`, `registry.pin`, `registry.attest`, plus `skill.publish` and `agent.configure` for agent pins; registry edits cannot grant domain publication.
- Errors: `signature_invalid` 422, `eval_gate_not_passed` 409, `selector_violation` 403.

## 9.12 Screens

Screens 16 (skills) and 17 (MCP connections).

## 9.13 Failure modes

- Hub unreachable: callout fails closed (`hub_not_leader`, `upstream_timeout`). agentgateway down: turns continue without tools ("tools unavailable"), no direct upstream path.
- KMS down: `credential_unavailable`, no plaintext cache beyond one call. Schema drift: `schema_digest` compared on `describe`, tool hidden. Guard metrics > 5 minutes old ⇒ canary paused.

## 9.14 Acceptance

1. Undeclared class acts as `none`: lost response ⇒ reconciliation card, no retry. 2. `reconcilable` without probe or with a mutating probe rejected. 3. Project-X-only caller, team credential, `project = Y` ⇒ `selector_violation`, upstream sees nothing. 4. `narrowable: false` absent from delegated `scp`; required ⇒ `delegation_denied`. 5. `enforcement: server` accepting an out-of-selector request fails eval, unpublishable. 6. Ungated `default` refused. 7. Tampered bundle never starts. 8. Rollback hits next wake only. 9. Guard rolls back within one evaluation interval, audited. 10. Revocation ⇒ `credential_revoked`. 11. Release scan: no credential in logs, events, tokens, pods, UI. 12. Over-limit output truncated, full result stored. 13. `server.json` round-trips. 14. Runtime cannot execute approvals; parallel or mixed effectful batch refused before dispatch. 15. Executables, interpreter entry points, executable eval checkers rejected.
16. Lost keyed response after `once`: one send before renewed approval, two total after, one effect; expired grant or inconclusive probe stops sends.
17. Lost reply with write-only revocation: authorized probe confirms without another write; revoked group or identity ⇒ zero unauthorized probes, nothing on old card, API or SSE replay; replay after takeover and PITR keeps one effect.

## 9.15 Decision records

ADR-0016, 0006, 0019, 0026, 0023, 0034, 0035.
