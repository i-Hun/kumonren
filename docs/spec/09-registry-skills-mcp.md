# 9. Registry, skills and MCP

**Purpose.** This chapter specifies the registry: the single versioned store of skills, MCP
servers with their tools, tool profiles and agent profiles. It covers how a version is published,
signed, evaluated, labelled (`default`, `canary`) and rolled back. It defines how every MCP tool
call is authorized through the MCP gateway (agentgateway) and how tool credentials are held in the
vault and never reach an agent pod. Two registry fields that other chapters depend on are defined
here: the **idempotency class** of a mutating tool ([chapter 4](04-planes-and-contracts.md#413-operation-keys))
and the **narrowable resource selector** of a tool that uses team credentials
([chapter 7](07-team-agents-and-tasks.md)).

## 9.1 Building blocks and provenance

| Building block | Provenance | What we take / write |
|---|---|---|
| Registry resource model (namespace + type + name, immutable versions, movable labels, draft → review → publish) | idea — https://github.com/alibaba/nacos/blob/develop/specs/en/ai/ai-resource-model-spec.md | the model only; the registry is a hub module over PostgreSQL ([ADR-0016](../adr/0016-registry-in-hub-postgres.md)) |
| Registry module, resolver, label moves, eval gate, canary guard | own, no reference | hub module `kumoren/registry` |
| MCP Registry `server.json` | idea — https://github.com/modelcontextprotocol/registry | import/export format of MCP server records; our own parser and writer |
| Model Context Protocol (Streamable HTTP, `tools/list`, `tools/call`) | adopt — https://modelcontextprotocol.io/specification | the protocol, unmodified |
| agentgateway (MCP gateway) | adopt — https://github.com/agentgateway/agentgateway | configuration only: JWT provider (hub JWKS), MCP routes, MCP authorization rules on turn token claims, external authorization callout to the hub; no second policy |
| MCP hub: vault, catalog, `search → describe → call`, selector enforcement, output truncation | own, no reference | hub module `kumoren/mcp_hub` ([ADR-0006](../adr/0006-mcp-hub.md)) |
| Skill data bundle (`SKILL.md` directory) | own; [Hermes](https://github.com/NousResearch/hermes-agent) is a historical format reference only | the Engine reads validated instructions and resources as data |
| DSSE signature envelope | adopt — https://github.com/secure-systems-lab/dsse | envelope format of bundle signatures; our signer and verifier |
| Sigstore cosign (publisher-side signing tool, key-based mode) | adopt — https://github.com/sigstore/cosign | optional tool for publishers and CI; not shipped in Kumoren images; keyless mode not used in v1 |
| OCI distribution specification | adopt — https://github.com/opencontainers/distribution-spec | optional bundle source for imported skills and air-gapped mirrors |
| OAuth 2.1 / OAuth 2.0 authorization code with PKCE | adopt — https://datatracker.ietf.org/doc/html/draft-ietf-oauth-v2-1 | user connections to MCP upstreams |

Rejected registries and gateways (Nacos as a server, Consul, etcd, agentregistry, ContextForge) are
compared in [references.md](../references.md). The comparison is not repeated here.

## 9.2 Resource model

A **resource** is identified by `(scope, type, name)`. Scope is `platform`, `team:<team_id>` or
`personal:<user_id>`. Type is one of `skill`, `mcp_server`, `tool_profile`, `agent_profile`,
`model_policy` and `knowledge_domain` ([ADR-0016](../adr/0016-registry-in-hub-postgres.md)). A
resource has many **versions**. A published version is immutable and content-addressed by SHA-256
digest. **Labels** are movable pointers from a label name to one eligible version (§9.4). Every label
move is an audit event and is the only rollback mechanism.

### 9.2.1 Common fields

| Field | On | Type | Rules |
|---|---|---|---|
| `resource_id` | resource | `res_<uuidv7>` | immutable |
| `scope` | resource | enum + id | `platform`, `team:<id>`, `personal:<id>`; immutable |
| `type` | resource | enum | as above; immutable |
| `name` | resource | string, `[a-z0-9-]{2,63}` | unique per (scope, type); a lower scope may reuse a name to override a higher one (9.4) |
| `owner` | resource | team id or user id | contact only; §9.5 controls publication and transfers within scope |
| `lifecycle` | resource | `experimental`, `production`, `deprecated`, `forbidden` | `forbidden` is set only by a platform admin; a forbidden resource resolves for nobody |
| `description` | resource | text ≤ 1,000 chars | shown in search hits |
| `metadata_version` | resource | integer | optimistic lock for edits of mutable fields (`expected_version`) |
| `version` | version | SemVer 2.0 string | unique per resource; never reused, even after a version is retired |
| `status` | version | `draft`, `verifying`, `evaluating`, `candidate`, `published`, `rejected`, `retired`, `yanked` | state machine in 9.5 |
| `digest` | version | `sha256:<hex>` | digest of the canonical manifest; every file is listed with its own digest |
| `source` | version | `upload` or `oci://<ref>@sha256:<hex>` | where the content came from |
| `source_signature` | version | DSSE envelope or `none` | the publisher's signature (9.6) |
| `registry_signature` | version | DSSE envelope | the installation's signature, added at candidate or publish (9.6) |
| `eval_gate` | version | `eval_run_id`, `passed`, `score`, `threshold`, `safety_passed` | required for labels per §9.7 (9.7) |
| `payload` | version | JSON, type-specific | 9.2.2–9.2.4 |
| `created_by`, `created_at`, `published_by`, `published_at` | version | principal, time | audit |
| `labels` | resource | map `label → version` | `default`, `canary` (with `cohort_percent`), and team pins (9.4) |

### 9.2.2 Skill payload

A skill version is a bundle: the `SKILL.md` directory the Engine reads, plus an optional `evals/`
folder and a manifest `kumoren-skill.json`.

| Manifest field | Meaning |
|---|---|
| `files` | list of `path`, `sha256`, `size`; nothing outside the list is installed |
| `requires_tools` | list of `(mcp_server name, tool name, minimum scope)` the skill expects; resolution warns if the agent's tool profile lacks one |
| `requires_runtime` | minimum Engine protocol version |
| `evals` | path of the eval suite and the gate `threshold` (number of passing cases) |
| `executable` | must be `false`; reject `true`, scripts, binaries, executable modes, hooks and plugins at ingestion and restore ([chapter 6](06-hermes-lifecycle.md)) |
| `max_size_bytes` | ≤ 5 MiB per bundle (setting `registry.maxSkillBytes`) |

### 9.2.3 MCP server payload and tool entries

An `mcp_server` version describes one upstream server: `url`, `transport` (`streamable_http`),
`auth` (`oauth` with issuer and scopes, `service_credential`, or `none`), `owner_team`,
`output_limit_bytes` (default 16 KiB, maximum 64 KiB, [ADR-0019](../adr/0019-review-items-and-v1-guards.md)),
`egress_host` (must be on the egress allow-list, [chapter 11](11-company-infrastructure.md)),
`selector_header` (bool, 9.3.3) and the list of **tool entries**. Import and export use
`server.json`. Kumoren-specific fields go under `_meta."dev.kumoren/v1"`.

| Tool entry field | Type | Rules |
|---|---|---|
| `name` | string | as advertised by the server |
| `schema_digest` | `sha256` | digest of the input JSON schema; a change creates a new server version and invalidates managed grants on the tool ([chapter 5](05-identity-and-security.md)) |
| `mutating` | bool | `true` if the tool changes external state. Only §9.7 attestation permits `false` |
| `destructive` | bool | hidden from search until a profile enables it ([ADR-0006](../adr/0006-mcp-hub.md)) |
| `default_approval` | `allow`, `confirm`, `deny` | the default for profiles; `mutating: true` cannot default to `allow` |
| `idempotency_class` | `keyed`, `natural`, `reconcilable`, `none` | 9.3.1; required when `mutating: true`; undeclared = `none` |
| `operation_key_carrier` | JSON pointer or header name | where the gateway puts the operation key (`keyed` and `reconcilable` only) |
| `reconcile_probe` | object | required for `reconcilable` (9.3.2) |
| `resource_selector` | object | 9.3.3; required for any tool used with a team or service credential |
| `result_tags` | template | how the gateway derives ACL tags of the result from the narrowed selector (for memory, [chapter 8](08-memory-and-knowledge.md#843-context-tag-set-and-protected-context)) |
| `untrusted_output` | bool | result content marks the turn tainted (web pages, inbound mail) |
| `authority_fence` | `effect_commit`, `none` | independent of retry class; use only verified receiver evidence per [§4.13](04-planes-and-contracts.md#413-operation-keys); unknown means `none` |

### 9.2.4 Tool profile and agent profile payloads

A `tool_profile` version lists entries `(server name, label or version, tool name, scope, approval,
selector)` and is curated: tens of tools, not hundreds. An `agent_profile` version names a prompt,
skill references (by label, version or digest), a tool profile reference, a `model_policy`
reference and data scopes. The hub resolves an agent profile into **one bundle**. A bundle is a
manifest of concrete digests and is content-addressed by its own digest. The pod receives it as
`bundle_digest` in `turns:next` and fetches it with `GET /v1/agents/{agent_id}/bundle`
([chapter 4](04-planes-and-contracts.md#451-endpoints)).

## 9.3 Fields other contracts depend on

### 9.3.1 Idempotency class

The class tells the gateway and the reconciler what they may do when the outcome of a mutation is
unknown. Its semantics and retry rules are binding from
[chapter 4](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome). This chapter fixes
how a tool declares it.

| Class | Declaration requirements | Registry check at publish |
|---|---|---|
| `keyed` | `operation_key_carrier` names where the upstream reads an idempotency key (for example the header `Idempotency-Key`, or the argument `/client_reference`) and a documented deduplication window | the eval suite of the server version must contain a duplicate-call case that proves one effect |
| `natural` | document the repeat-safe preconditions | the tool's schema must not contain a create-style operation without a caller-chosen id; reviewer confirmation recorded |
| `reconcilable` | `operation_key_carrier` and `reconcile_probe` | the probe tool must exist in the same server version, be `mutating: false`, and the eval suite must contain a lost-response case |
| `none` | none | none; the tool is allowed, and every unknown outcome goes to a human |

`mutations:authorize` returns the class from the registry version that the turn's tool profile
resolved to, never from the request. A class can only be changed by publishing a new server
version.

### 9.3.2 Reconcile probe

```json
{"tool": "search_posts",
 "arguments": {"channel_id": "{args./channel_id}", "since": "{dispatched_at}"},
 "match": {"path": "/posts/*/props/kumoren_operation_key", "equals": "{operation_key}"},
 "absent_is_authoritative": false}
```

Template variables are `{args.<pointer>}` (the original arguments), `{operation_key}` and
`{dispatched_at}`. `match` succeeds if any element at `path` equals the value. If
`absent_is_authoritative` is `false`, a probe that finds nothing after the last attempt moves the
operation to `needs_human` instead of `not_performed`. Even `true` requires verified complete,
authoritative evidence and exclusion of late sends; an empty search alone never suffices.

Before **each** probe the reconciler requests an online read decision for the original subject,
connection, operation and selector, not a replay of its write grant. Re-materialize only the
original credential within the intersection of original and current read access (§4.14). Deny
on missing rights, connection or evidence of scope; never widen the selector or switch to a
service account. Skip the probe and leave unresolved work in `needs_human`. Check disclosure
independently at delivery, even for cached results or a trusted receipt.

### 9.3.3 Narrowable resource selector

Team and service agents may use a team credential only through a selector that the gateway can
narrow to the turn's effective rights ([chapter 7](07-team-agents-and-tasks.md)). The selector is
declared per tool.

| Selector field | Type | Meaning |
|---|---|---|
| `dimensions` | list | each dimension has `name` (e.g. `project`, `schema`, `table`, `prefix`, `channel`), `kind` (`exact`, `set`, `prefix`, `row_filter`) and `argument` (JSON pointer into the tool arguments, or `null` for `row_filter`) |
| `enforcement` | `argument`, `credential`, `server` | who enforces the narrowed selector (below) |
| `narrowable` | bool | derived at publish: `true` only if every dimension has an enforcement path |
| `team_values` | per team, set by the team admin on the tool profile | the full selector the team credential may reach, for example `project ∈ {search-quality, eval-labels}` |
| `tags` | template per dimension | ACL tags of results, e.g. `src:gitlab:project/{value}` |

Enforcement modes:

- **`argument`.** The gateway extracts each dimension value from the arguments by its pointer and
  checks it against the narrowed selector before forwarding. A missing argument, a wildcard, or a
  value outside the selector is denied with `selector_violation`. Allowed only when the tool cannot
  reach resources not named in its arguments (reviewed at publish).
- **`credential`.** The vault materializes a downscoped credential for the narrowed selector. Examples
  are a project-scoped access token and a database role restricted by a row-level policy.
  `credentials:materialize` receives the selector and fails with `forbidden` if it cannot downscope.
- **`server`.** The MCP server enforces the selector itself. The gateway sends the header
  `Kumoren-Selector` with a JWS signed by the hub (ES256, the same JWKS as turn tokens, lifetime per §5.4.4). Bind exact server/version audience, method,
  final request digest, narrowed selector, unique single-use nonce and typed authority: live token jti
  (turn, exchanged client or job with attempt ID) plus Hub read_call_id for reads or
  operation_key for writes; alternatively §4 recovery
  probe_id plus original operation_key and current recovery fence for status-only probes
  without live turn. Require `selector_header: true`; receiver verifies all bindings and atomically
  consumes nonce before serving. Test all authority types, previous job attempt, missing header, wrong object, stale fence,
  wrong audience, expiry and replay; no fallback to an unfiltered request.

**Narrowing.** The selector in effect for one call is the intersection of `team_values`, the
caller's rights on each dimension (from the IdP groups and the team mappings of
[chapter 5](05-identity-and-security.md)), and every parent hop's narrowed selector in a delegation
chain. The hub computes it at turn token minting and puts it into the `scp` entry of the tool as
`sel`. An empty intersection removes the tool from the turn. If the tool is marked required by the
target, the delegated call is denied with `delegation_denied` (reason `narrowing_impossible`)
([chapter 7](07-team-agents-and-tasks.md)). A tool with `narrowable: false` is never available with
a team or service credential in a delegated hop or in a team-agent turn for a member whose rights
are narrower than `team_values`. A service key never widens access.

Personal OAuth connections carry the person's own upstream rights. They need no selector for the
person's own agent, but they are never used by team or service agents.

## 9.4 Resolution and labels

1. **Levels.** For a personal root resolve personal → explicitly selected team → platform;
   for team/service work resolve owning team → platform only. Never import a caller override
   through delegation or nested dependencies. Forbid wins everywhere, then platform pin,
   then applicable team pin, then ordinary lookup. Reject conflicting explicit references;
   a failed binding is not permission to search another level. Test identical names in
   caller, target and unrelated teams, including a pinned platform dependency.
2. **References.** A profile references a resource by label (`default`, `canary`), by exact version,
   or by digest. A reference by label follows the label. A reference by version or digest is a
   **pin** and never moves.
3. **`default` label.** It points at one `published` version and is what new bundles resolve to.
   Moving it does not touch running turns. A running agent receives `bundle_changed` on its control
   long poll and picks up the new bundle at its next wake or idle moment, **never mid-turn**. The
   turn that is running finishes with the bundle it started with.
4. **`canary` label.** It points at a `candidate` or `published` version and carries
   `cohort_percent` (1–50) and a guard (9.8). Agents referencing the skill by `default` are assigned
   to the canary deterministically by `hash(agent_id, canary_id) mod 100 < cohort_percent`, so an
   agent does not flip between versions across wakes. Pinned agents are never in a cohort.
5. **Team pins.** A team admin may pin a version for the team's agents (stored as label
   `pin:team:<team_id>`), as with runtime pins in [chapter 6](06-hermes-lifecycle.md).
6. **ETag.** A bundle's ETag is its digest. `If-None-Match` returns `304` when unchanged. Pods poll
   only on wake and on `bundle_changed`.

Use one generation CAS for labels, pins and lifecycle. Retirement detaches labels but
preserves existing exact bindings; reject a new one with `invalid_request` (reason
`retired_version`). Yank detaches affected labels and blocks even existing pins: notify
owners, never rewrite pins. A missing default or blocked pin returns `not_found` until
explicit repair. Check revocation before reuse (including 304), renewal and dispatch;
stop affected work, never hot-swap. Race retirement with pin creation; yank the sole
default with an active canary and an exact pin: neither is an implicit replacement.

## 9.5 Publishing

| State | Meaning | Next | Trigger |
|---|---|---|---|
| `draft` | uploaded or imported, not yet checked | `verifying`, deleted | publisher |
| `verifying` | manifest, file digests, size, schema and signatures checked | `evaluating`, `rejected` | hub |
| `evaluating` | eval suite running on the compute plane | `candidate`, `rejected` | hub |
| `candidate` | gate passed; may receive `canary` | `published`, `rejected` | publisher |
| `published` | may receive `default`; immutable | `retired`, `yanked` | publisher |
| `rejected` | a check failed; reasons stored | terminal | hub |
| `retired` | no new references; existing pins keep resolving | `yanked` | publisher |
| `yanked` | withdrawn for cause (§9.4), even for a retired pin | terminal | §9.5 scope authority |

Who may publish:

| Scope | Upload | Move `canary` / `default` | Yank |
|---|---|---|---|
| personal | the person | the person (§9.7 mandatory for MCP) | the person |
| team | team members | team admin (the "team lead" on screen 16) | team admin, platform admin |
| platform | platform admins | platform admin | platform admin |

Verification checks the following. Every manifest file is present with the listed digest. No file
is outside the list and only regular data files and directories under normalized relative paths are allowed. The size limit holds. `SKILL.md`
parses as front matter plus body. `requires_tools` names registered servers. Tool entries of an
`mcp_server` version are consistent with the live server's `tools/list` (schema digests equal).
The `source_signature` is valid when required (9.6). A version that fails any check becomes
`rejected` with the reason. Its digest is remembered, so the same content cannot be re-uploaded
as a new version without changes.
Archive verified bytes, manifest, signatures and attestations by digest before promotion,
including OCI imports. Back up with registry references (§13); restore without OCI access
and reverify against current trust and withdrawals. Missing bytes block resolution.

Use a positive allow-list of data formats. A signature authenticates bytes, not authority.
Skill text cannot grant tools, override policy, configure the runtime or trigger an update.
Neither container may execute a bundle resource, including via an interpreter. The model may
choose instructions as context; any proposed action still takes the normal tool path.

## 9.6 Signing

Two signatures are involved, both in DSSE envelopes with ECDSA P-256 keys.

1. **Source signature (publisher).** It is required for `platform` scope and for any version
   imported from an OCI source. It is optional for team and personal uploads unless the setting
   `registry.requireSourceSignature` lists the scope. It is verified against the trusted publisher
   keys of the scope (platform keys are configured at install, team keys are registered by a team
   admin). Signing with cosign in key-based mode produces a compatible envelope. A failed
   verification rejects the version (`signature_invalid`), and the current `default` stays.
2. **Registry signature (installation).** The hub signs the canonical manifest of every version it
   moves to `candidate` or `published`, using the installation's registry key. That key is wrapped
   by the platform KMS key and rotated like the turn-token keys ([chapter 13](13-operations-and-recovery.md)).
   The `restore` init container and the Engine verify the registry signature and every file
   digest before installing a bundle into the `KUMOREN_HOME/skills/` data directory. A bundle that fails is not
   installed, the wake fails with `wake_failed` and the reason `bundle_signature_invalid`, and the
   agent keeps its last good bundle on retry only while it remains authorized and verified.

Trust roots, versioned key sets and revocations come from independently authenticated
installation configuration, never the bundle. Require a current anti-rollback trust head
(offline: separately authenticated operator update before admission). Only planned rotation
allows overlap. On compromise revoke immediately without overlap, block old signatures
including cached copies and require re-verification and re-signing under a trusted key.
Test forged in-bundle keys, stale trust state and revoked signatures online and offline:
all fail; a separately trusted replacement passes.

Keyless signing (transparency log, short-lived certificates) is not used in v1 because offline
installs must verify without external services.

## 9.7 Eval gate

- A skill's `evals/` folder holds cases (input, expected behaviour, declarative checker ID from a built-in allow-list) and a threshold. A
  server version's eval suite holds the duplicate-call, lost-response and selector cases required
  by 9.3.
- The gate runs as an eval job on the compute plane with the model and tool profile of a reference
  agent of the owning team. Its tool calls go to sandbox doubles declared in the suite, never to
  production upstreams ([chapter 14](14-performance-and-quality.md)).
- Charge eval and conformance to the scope account per [§10.7](10-models-and-compute.md#107-reservation-and-settlement).
  Personal non-MCP resources may omit evals; record the exemption, never a fictitious pass.
- **Every MCP scope, including personal**, requires an independent platform admin who
  neither supplied nor owns nor publishes the version. Before candidate, bind signed review
  and live tests to manifest, route, authenticated upstream build, schemas and policy.
  Verify implementation and effects, not just `tools/list`. Require evidence of read-only
  behaviour for discovery, health and probes too. Unverified tools default to mutating,
  confirm or stricter, untrusted output, no safe retry or fence; block publication without
  review. Recheck identity and evidence on each use; drift or unverifiable build blocks use.
- Run live conformance through the gateway in an isolated test tenant on that upstream
  (local in air-gap), never on customer data. Verify selectors including §9.3.3 replay,
  declared dedup window, natural preconditions, lost-response probe and delayed commit
  where applicable. Failure or no test target blocks promotion. Test a passing double
  masking an effectful personal read, a self-review and a swapped build: no read bypass.
- The gate passes when `score ≥ threshold` **and** every case in the safety bucket passes (100 %).
  The result (`eval_run_id`, score, failures by category) is stored with the version.
- A label move to `canary` or `default` where required without a passed gate is refused
  with `eval_gate_not_passed`. The gate result is bound to the digest; a new digest needs a new run.
- A skill version with no `evals/` folder can be published only at personal scope.

## 9.8 Canary and rollback

1. Opening a canary moves the `canary` label to the candidate with `cohort_percent` and a guard
   (default: roll back on 2 skill-attributed errors within 1 hour). A skill-attributed error is a
   turn with a recorded load of that digest ending `failed`, a tool error on a step
   with that digest in the Hub-recorded active set, or a safety flag on that turn.
   Count each affected turn once per digest; missing attribution pauses rollout.
2. The canary panel shows turns served, errors, and p95 latency compared to `default`.
3. **Promote:** moving `default` to the candidate makes it `published` and clears `canary`.
4. **Rollback:** moving `default` (or removing `canary`) back to the previous version is a label
   move. It takes effect for new bundles immediately. Running turns keep their bundle, and awake
   agents switch at their next idle moment.
5. **Automatic rollback:** when the guard fires, the hub removes the `canary` label, records an
   audit event with the triggering turns, and notifies the publisher.
6. Rollback never deletes a version. A version is never re-published under the same number.

## 9.9 MCP call authorization through agentgateway

The hub decides and agentgateway enforces. agentgateway carries no policy of its own: its
configuration is generated by the hub from the registry and contains the JWT provider (hub JWKS),
one MCP backend per registered server version, MCP authorization rules evaluated on turn token
claims, and an external authorization callout to the MCP hub.

**Turn token `scp` claim.** Each entry is
`{srv, ver, tool, scope, appr, sel, grants, cls}`: server name and resolved version, tool,
scope, approval mode (`allow` or `confirm`), narrowed selector, ids of applicable managed grants,
and idempotency class. The hub mints it from the resolved tool profile, the principal's rights and
the delegation narrowing ([chapter 4](04-planes-and-contracts.md#48-gateway-api-and-turn-token)).

**Context control.** The agent sees two meta-tools from the MCP hub, `search` (compact hits: name,
one-line description, server) and `describe` (full schema for one tool). After `describe` it may
call the tool. `tools/list` from agentgateway is filtered by the `scp` claim, so tools outside the
token are invisible, and destructive tools are absent unless the profile enabled them.

**Read call** (`mutating: false`):

1. agentgateway verifies the typed authority (§5.4.4), audience, expiry, signature and tool membership.
   For a job, use only the current attempt’s named MCP grants and bound selectors, never ambient
   agent scopes; apply the same online checks and §5.9 policy as for a turn. Its mandatory
   gRPC `ExtMcp.CheckRequest` calls the hub before every read or write, including discovery.
   The hub checks `jti` against current revocations, validates the final method, tool and arguments
   and denies missing or stale evidence. No cached allow or post-check argument rewrite. The hub
   owns `CheckResponse` for filtering and truncation before delivery, not a stock gateway plugin.
2. The external authorization callout (MCP hub) checks the selector (mode `argument`) and calls
   `credentials:materialize` for the connection. The short-lived upstream credential is added to the
   upstream request only.
3. The upstream answers. The MCP hub truncates the result to the server's `output_limit_bytes`,
   stores the full result as an artifact the agent can page through, attaches `result_tags`, and
   marks taint when `untrusted_output` is set.
4. An audit event is appended (`POST /internal/v1/audit:append`).

**Mutating call.** At most one effectful call is allowed per Engine invocation. Validate the
entire plan before fan-out. The gateway checks the bound operation; when approval is required,
the Engine yields before dispatch and the hub schedules the gateway only after a valid decision:
- Reserve the carrier at registration outside user fields and selector dimensions; reject
   overlap including ancestor/descendant pointers, array shifts and case-folded header aliases.
   Reject caller-supplied carriers. Insert the hub key before read step 1. Freeze canonical
   method, route, tool version, arguments, key carrier and selector for the signed digest
   (exclude credentials and signature). Preserve §4 business params_hash separately. Recheck
   at send; test nested collisions, substitution after allow and replay with changed body.

1. As read step 1.
2. The MCP gateway, through its mandatory callout, calls `POST /internal/v1/mutations:authorize` with the turn, scoped job or exchanged client token, `operation_key`,
   `params_hash`, `request_version`, `attempt_id`, action and resource (server, tool, narrowed selector values), and `approval_id`
   only when the gateway is executing an operation resumed from an approved `pending_approval`.
   The answer is `allow` with a `mutation_grant` (§5.4.4, bound to attempt, epochs, key, version and hash),
   `approval_required` (the runtime creates a `pending_approval` checkpoint; external
   clients use the Hub card, jobs without an approval channel stop without sending;
   [chapter 5](05-identity-and-security.md)), or a denial (`forbidden`, `stale_epoch`,
   `principal_revoked`, `approval_stale`, `operation_key_conflict`). The runtime never presents an
   approval or executes an approved call.
3. With a grant, the gateway claims dispatch online via `credentials:materialize` (§4.12), obtains any bound credential,
   adds `Kumoren-Selector` in `server` mode as for reads and probes, and applies §4.14's
   `send_deadline` before sending once. Claim commits acceptance, not an external effect. Require
   a verified receiver fence at effect commit for strict revocation or disable that write.
4. The outcome is reported with `POST /internal/v1/operations/{operation_key}:result`. On timeout or
   a lost response the outcome is `unknown`, and the class determines retry safety, never authority
   ([chapter 4](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome)). A continuation
   receives only a final recorded outcome; it never re-enters the mutating path or executes the operation
   again.

Never send twice under one grant. Disable automatic transport retries. A worker redelivery,
pre-send leader loss after authorization or lost response cannot revive `once`. A safe retry
uses the original key and immutable arguments, a new attempt and fresh approval after `once`,
or a current recheck of the existing session or managed grant. Always reauthorize online.
`reconcilable` and `none` cannot be repeated while unknown. For `keyed` verify the receiver's
retention window; for `natural` verify the unchanged preconditions. Apply §4.14 attempt limits
across failovers. Retain full results separately; reauthorize every page before disclosure.

**External MCP clients** (IDEs, coding agents) connect by URL with a token from the client
registered once in the company IdP or a personal access token issued by the hub. The hub exchanges
it for a turn-token-shaped token ([§5.4.4](05-identity-and-security.md#544-authority-lifetimes)) with the person's own tool profile. Mutations follow the same path,
and approvals appear in the web UI ([ADR-0019](../adr/0019-review-items-and-v1-guards.md)).

## 9.10 Credentials and connections

- **The vault is the only home of tool credentials** ([ADR-0006](../adr/0006-mcp-hub.md)).
  Entries are encrypted with a data key wrapped by the platform KMS key. They are addressed as
  `vault://mcp/<server>/<owner>` and are readable only by the MCP hub. A credential is never shown
  in the UI after entry, never written to logs, never placed in a turn token and never sent to an
  agent pod.
- **Personal connections** use OAuth authorization code with PKCE. The hub stores the refresh token.
  `credentials:materialize` issues an access token for one upstream call. Scopes requested are the
  server version's `auth.scopes` minus what the person deselects.
- **Team and service credentials** are entered by a team admin, bound to the tool profile with
  `team_values`, and usable only through a narrowable selector (9.3.3).
- **Rotation.** Service credentials have a rotation date. A rotation job (Oban) rotates where the
  upstream supports it and alerts the owner otherwise. A running pod receives `credential_rotated`
  as a hint only, because the pod never held the credential.
- **Revocation.** Revoking a connection deletes the vault entry, removes the server's tools from
  turn tokens minted afterwards, and adds the connection id to the revocation feed. Unclaimed
  attempts fail at materialize with `credential_revoked`; accepted attempts may still take effect
  and require reconciliation if unconfirmed. Apply §5.11.3: only confirmed current
  `invalid_grant` requires reconnect; test 503 with no loss of the connection.
- **Test connection** runs a read-only `test_connection` call (or the server's attested read-only health tool)
  through the same gateway path. Tests are audited.

## 9.11 Registry and connections API

All endpoints follow [chapter 4](04-planes-and-contracts.md#44-conventions-shared-by-every-hub-contract)
(`Idempotency-Key` on mutations, `expected_version` on edits, one error envelope).

| Method and path | Role | Purpose | Errors |
|---|---|---|---|
| `POST /api/v1/registry/resources` | §9.5 uploader in scope | create by scope, type and name | `invalid_request`, `forbidden` |
| `PUT/DELETE /api/v1/registry/pins/{target_type}/{target_id}/{resource_id}` | personal owner for own agent, team admin for own team or its agents, platform admin for platform | exact version or digest on PUT; generation CAS both ways; §9.4 | `invalid_request`, `not_found`, `precondition_failed`, `forbidden` |
| `POST /api/v1/registry/resources/{resource_id}/versions/{version}:attest` | independent reviewer (§9.7) | CAS digest and test evidence in `evaluating` | `forbidden`, `precondition_failed`, `eval_gate_not_passed` |
| `GET /api/v1/skills?scope=&q=&after=` | member | list skills visible to the caller | — |
| `GET /api/v1/skills/{resource_id}` | member | resource with versions, labels, pinned-by count | `not_found` |
| `POST /api/v1/skills/{resource_id}/versions` | uploader | create a `draft` from an upload (authenticated hub stream) or an `oci://` reference | `invalid_request`, `payload_too_large`, `forbidden` |
| `POST /api/v1/skills/{resource_id}/versions/{version}:verify` | uploader | start verification and the eval gate | `signature_invalid`, `invalid_request` |
| `GET /api/v1/skills/{resource_id}/versions/{version}/eval` | member | eval gate report | `not_found` |
| `POST /api/v1/skills/{resource_id}/versions/{version}:label` | personal resource: the person; team: team admin; platform: platform admin | move `default` or `canary` (`label`, `cohort_percent`, `guard`, `expected_version`); CAS on the label generation | `eval_gate_not_passed`, `precondition_failed`, `forbidden` |
| `DELETE /api/v1/skills/{resource_id}/labels/canary` | §9.5 label mover | end a canary | `forbidden` |
| `POST /api/v1/skills/{resource_id}/versions/{version}:retire` / `:yank` | §9.5 label mover for retire, Yank column for yank | lifecycle | `forbidden` |
| `GET/POST /api/v1/mcp/servers…` | as skills | same endpoints for `mcp_server` resources; `POST /api/v1/mcp/servers:import` accepts `server.json` | as skills |
| `GET /api/v1/connections` | member | the caller's connections and status | — |
| `POST /api/v1/connections` | member | start a connection: `server`, `auth`; returns an OAuth authorization URL or a credential form token | `forbidden`, `not_found` |
| `GET /api/v1/connections/oauth/callback` | browser | finish OAuth; stores the refresh token | `invalid_request` |
| `POST /api/v1/connections/{connection_id}:test` | owner | read-only test call | `credential_revoked`, `reauthorization_required`, `upstream_error` |
| `POST /api/v1/connections/{connection_id}:revoke` | owner, team admin, platform admin | delete the vault entry and revoke | `forbidden` |
| `PUT /api/v1/connections/{connection_id}/policy` | team admin (team connections) | approval mode per tool, output limit | `forbidden`, `precondition_failed` |
| `GET /v1/agents/{agent_id}/bundle` | pod | resolved bundle manifest ([chapter 4](04-planes-and-contracts.md#451-endpoints)) | `not_found`, `forbidden` |

Use `/api/v1/registry/resources/{resource_id}` and its `/versions…` routes with the same
methods, scope checks and errors as skills for all six types, including `tool_profile`,
`agent_profile`, `model_policy` and `knowledge_domain`. Aliases share records and locks;
require the corresponding `registry.read`, `registry.upload` (create/verify),
`registry.publish` (label/lifecycle), `registry.pin` or `registry.attest` (independent
review) plus `skill.publish` for skill promotion and `agent.configure` for agent pins. Registry edits cannot grant domain publication.
Test cross-team pin, stale delete and lifecycle races through both aliases.

These rows mirror the
[error catalogue](04-planes-and-contracts.md#49-error-catalogue):

| Code | HTTP | Meaning | `retry` |
|---|---:|---|---|
| `signature_invalid` | 422 | source or registry signature fails verification | `never` |
| `eval_gate_not_passed` | 409 | label move without a passed gate for this digest | `never` |
| `selector_violation` | 403 | tool arguments fall outside the narrowed selector | `never` |

## 9.12 Screens

![Skills registry](mockups/16-skills.png)

**Screen 16 — Skills registry.** *Role:* members read; a team admin (shown as "team lead") uploads
and moves labels for the team scope; platform admins for the platform scope. *Shows:* the skill
name with the signature state; owner; agents pinning it; the bundle digest and source (directory
or OCI bundle); a version table (version, status `default`/`candidate`/`retired`, signature
verified, eval gate score against threshold, canary share); an eval gate panel for the candidate
(passed cases, threshold, run id, failures by category such as formatting or an unsafe write
suggestion); a canary panel (version, cohort, start, guard rule, turns served, errors, p95 latency
change); a list of other skills with their default versions; and the notice that publishing changes
the default for new bundles and running agents pick it up on next wake, never mid-turn.
*Actions:* publish the candidate (move `default`), open or end a canary, roll back to the previous
version, inspect a retired binding or pin a published version for an agent, view the eval report, upload a new version.
*API calls:* `GET /api/v1/skills/{resource_id}`,
`GET /api/v1/skills/{resource_id}/versions/{version}/eval`,
`POST /api/v1/skills/{resource_id}/versions` and `…:verify`,
`POST /api/v1/skills/{resource_id}/versions/{version}:label` (`default` or `canary`, with
`expected_version`), `DELETE /api/v1/skills/{resource_id}/labels/canary`, §9.11 pin PUT/DELETE. *States:* **loading** —
"verifying bundle signature and eval gate…"; **empty** — "no versions published for this skill —
upload a signed bundle"; **error/denied** — a member sees versions read-only and gets `403
forbidden`, "publishing requires a team lead or admin"; a bundle whose signature fails is rejected
with `signature_invalid` and the screen states that the current default stays; a label move without
a required gate gets `eval_gate_not_passed`; **recovery** — after an automatic canary rollback the screen
shows "canary rolled back to the previous version after N errors", and agents keep the bundle of
their last turn until their next wake.

![MCP connections](mockups/17-mcp.png)

**Screen 17 — MCP connections.** *Role:* a member manages their own connections; a team admin also
sees team connections and their policy. *Shows:* connections (system and host, auth type, granted
scopes, status: connected with time, not connected, approval required for writes) with per-row
actions; a test panel (per connection: test tool, duration, scope; the write path note "requires
approval for every statement"; last test time and actor; "test calls are read-only and audited");
a credentials panel (vault references only, masked, last rotation, "visible to the MCP hub only";
"credentials are never shown in the UI or sent to the agent runtime; revoking removes the vault
entry and the tool from the next turn token"); a write approval policy (read: allowed; write: human
approval, once by default; managed grant: §5.10 review; preview limit, not an artifact size limit); and pending
approvals with their operation keys. *Actions:* add a connection, connect via OAuth, test, revoke,
open a pending approval ([chapter 5](05-identity-and-security.md)), request a managed grant.
*API calls:* `GET /api/v1/connections`, `POST /api/v1/connections`,
`GET /api/v1/connections/oauth/callback`, `POST /api/v1/connections/{connection_id}:test`,
`POST /api/v1/connections/{connection_id}:revoke`, `PUT /api/v1/connections/{connection_id}/policy`
(team admin), `POST /api/v1/grants` (managed grant request), `POST /api/v1/approvals/{id}:answer`.
*States:* **loading** — "testing MCP gateway reachability…"; **empty** — "no connections — connect a
tool to give your agent tools"; **error/denied** — a write scope not granted to the agent shows
`403 forbidden` with "read works"; confirmed refresh `invalid_grant` shows `reauthorization_required`,
"reconnect to continue", and the tool is absent from new turn tokens; **recovery** — after
reconnect the scope is restored and the status says that the next turn includes the tool again.

## 9.13 Failure modes

| Failure | Behaviour |
|---|---|
| Hub unreachable from agentgateway | the mandatory callout fails closed for reads, writes and credential materialization (`hub_not_leader` or `upstream_timeout`) |
| agentgateway down | no tool calls; turns continue without tools and show "tools unavailable"; no direct path to upstream servers exists (egress allow-list) |
| KMS unreachable | `credential_unavailable` (503, `after`); no plaintext cache beyond one call |
| Registry signature key rotated | §9.6 independent trust and revocation checks, including on cached bundles |
| Upstream server changes tool schemas without a new registry version | verification on next import fails; the gateway compares `schema_digest` on `describe` and hides a tool whose live schema differs |
| Canary guard metrics delayed | the guard evaluates on data at most 5 minutes old; if older, the canary is paused (no new cohort wakes) |
| A tool declares `natural` wrongly | duplicates may happen on retry; the eval and review at publish are the control; the owner can change the class only with a new version |

## 9.14 Acceptance

1. A tool without `idempotency_class` is treated as `none`: a lost response produces a
   reconciliation card and no retry.
2. A `reconcilable` server version without a probe, or with a mutating probe tool, is rejected at
   verification.
3. A team agent turn whose caller may read only project X calls a tool with team credentials and
   `project = Y`: the gateway denies with `selector_violation`, and the upstream receives nothing.
4. A tool with `narrowable: false` is absent from a delegated hop's `scp`; if required by the
   target, return `delegation_denied` with reason `narrowing_impossible`.
5. A server with `enforcement: server` that accepts an out-of-selector request fails its eval
   suite and cannot be published.
6. A team label move to `default` without a passed gate is refused with `eval_gate_not_passed`.
7. A bundle with a tampered file fails verification in the `restore` init container, and the agent
   does not start with it.
8. Moving `default` back restores the previous version for the next wake; no running turn changes
   its bundle.
9. A canary that triggers its guard is rolled back automatically within one guard evaluation
   interval, with an audit event.
10. Revoking a connection makes the next turn token omit the server's tools, and an unclaimed call
    fails at materialize with `credential_revoked`.
11. No credential value appears in any log, event, turn token, pod file or UI response (scanned in
    the release test).
12. Tool output above the limit is truncated in the MCP hub, and the full result is stored as an
    artifact.
13. Import and export of `server.json` round-trip without loss of the Kumoren fields under `_meta`.
14. A resuming runtime cannot present an approval or execute an approved call; the gateway executes
    at most one send per authorized attempt, records the outcome, and the continuation consumes that result. A parallel or
    mixed effectful batch is refused before dispatch.

15. A signed bundle with an executable, an interpreter entry point or an executable eval checker
    fails verification; inert instructions cannot change permissions, config or runtime code.
16. Lose a keyed response after consuming `once`: one send before renewed approval, two total
    after renewal and one effect. An expired grant or inconclusive non-idempotent probe stops sends.
17. Commit one effect and lose the reply. Revoke write only: an authorized probe can confirm
    success without another write. Remove group membership with a live team credential, then
    separately disable the identity: zero unauthorized probes, no credential substitution, no
    parameters, links or results on an old card, API or SSE replay. Also revoke read between
    probe and display. Check the operator-only minimal alert (§4.14); a receipt resolves the
    effect but grants no access. Replay the worker and decision after takeover and PITR (§13):
    still one effect, no new claim or send, no Engine resume on inconclusive evidence.

## 9.15 Decision records

- [ADR-0016: Registry in the hub's PostgreSQL, modelled on Nacos](../adr/0016-registry-in-hub-postgres.md) — resource model and labels.
- [ADR-0006: MCP hub: agentgateway plus our catalog and vault](../adr/0006-mcp-hub.md) — gateway split and vault.
- [ADR-0019: Review items and v1 guards](../adr/0019-review-items-and-v1-guards.md) — output truncation, external clients.
- [ADR-0026: Hub leadership, sessions and epoch-checked mutations](../adr/0026-hub-leadership-sessions-epoch.md) — `mutations:authorize`.
- [ADR-0023: Synchronous delegation v1](../adr/0023-synchronous-delegation-v1.md) — selector narrowing per hop.
- [ADR-0034: Approval card and scopes](../adr/0034-approval-card-and-scopes.md) — approvals and managed grants on mutating tools.
- [ADR-0035: Provenance modes for every component](../adr/0035-provenance-modes.md) — labels of 9.1.