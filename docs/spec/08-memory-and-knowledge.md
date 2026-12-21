# 8. Memory and knowledge

## 8.1 Building blocks and provenance

Inventory: [§3.2](03-components.md#32-full-provenance-table); hub module `kumoren/memory`. Pods never reach a memory service; all reads/writes go through the hub.

### 8.1.1 Typed Gleam port (KUM-MEMORY-PORT)

- Memory has one path: M03 `MemoryPort` adapter calls M01 Hindsight (API, not database) through M02 tenant and validator extensions; no second engine, vector index or fallback store behind the port.
- Operations recall/get/list/export, retain/correct/invalidate, delete (cascades to derived content); results distinguish denial/missing/version-conflict/unavailable. Banks and `reflect` optional; without banks enforce equal isolation or reject the adapter.
- Adapter switch migrates nothing. Hub derives bank and filters from the principal; client-selected tenants rejected; unscoped background extraction disabled.

## 8.2 Levels, carriers and banks

- Levels personal/team/organisation. `KUMOREN_HOME` files travel in the `home` snapshot; `state.db` is a disposable cache.
- Banks (writer → reader): `u:<user>` person, their agent → that person; `ta:<agent>/<ctx>` team agent in that caller context → same context, caller; `t:<team>` hub only, after review (§8.6) → members, team agents by ACL; `o:<domain>` connectors → everyone by source ACL; `o-pages` hub on steward publish → authorized readers.
- Project items need `t:<team>` + `project:<id>` access; membership alone grants none.
- Banks come from turn-token claim `mem` ([§4.8](04-planes-and-contracts.md#48-gateway-api-and-turn-token)) with operations `read`/`retain`/`propose`; Engine selects only within it. Unknown bank ⇒ `not_found`, no fallback.

## 8.3 Provenance record

- Hub record per item (RLS): `memory_id` (`mem_<uuidv7>`), `bank`, `kind` (`fact`/`observation`/`document`/`decision`/`convention`/`snippet`/`page_version`/`proposal`), `source_kind` (`turn`/`tool_result`/`document_upload`/`connector`/`proposal`/`compression`/`correction`), `source_ref`, `principal`, `agent_id`, `turn_id`, `chain_id`, `call_id`, `acl_tags`, `acl_digest`, `taint`, `derived_from`, `confidence`, `version`, `valid_until`, `superseded_by`, `review_at` (default 180 days), `created_at`, `forgotten_at`.
- Adapter binds hub ID+version to each item; missing/mismatched ⇒ reject; provider metadata is not authority.
- Append-only: correction (`PUT …/facts/{memory_id}`) = new item (`source_kind: correction`, `derived_from` old). Deletion only per §8.10; audit keeps a content-free entry.

## 8.4 ACL model and derived data (closes B04)

### 8.4.1 ACL tags

`user:<usr>`, `team:<team>`, `project:<id>`, `group:<idp-group>`, `src:<system>:<object>` (live via connector), `ctx:<caller-context>`, `pii`, `audience:<policy-version>`; reader must satisfy all. Empty ⇒ `invalid_request`.

### 8.4.2 Derivation rule

Derived tags = union of inputs' tags, computed by hub. Session/memory files: Engine supplies `KUMOREN_HOME/kumoren/acl.json`; hub checks coverage, adds lineage. Only a consented §8.6.2 excerpt is released.

### 8.4.3 Context tag set and protected context

- Context tag set = union of all context; Engine reports it per step in `step.finished`; hub recomputes and unions both, never picks the larger. Unresolved inputs block use and persistence.
- Protected = narrower than the target carrier's default audience (personal agent: any tag beyond `user:<self>`). Never writes unmanaged files (`MEMORY.md`, `USER.md`, skills, `/work`): stage separately, discard unsafe before commit, audit rejection. Never auto-retains into a wider-reader bank; into `u:` only with full tag set attached.
- Inseparable mixed input ⇒ isolated `no_persist` session. Tainted turns never auto-retain; tainted item reaches `u:` only by explicit user action ("remember this").

### 8.4.4 Checked at every reuse

Read/write/recall/export/restore recheck current rights and lineage; missing lineage/authority denies item and descendants; no hidden counts, snippets, edges. Apply [§13.6.6 deny gate](13-operations-and-recovery.md#1366-deny-journal-and-protected-head).

### 8.4.5 Restore

Only a trusted hub filter reads original snapshots; no pod (incl. `restore`), browser or job gets original archives, storage credentials, original handles, excluded bytes.

1. Pin agent, wake, epoch, head `(generation, manifest_sha256)`; verify signature, digests, sizes, safe paths, signed entry index; reject invalid signatures, ambiguous paths, unindexed entries, inconsistent digests.
2. Per entry resolve original principal and caller context, apply §8.4.4, exclude denied/unknown entries and descendants; inseparable dependencies ⇒ withhold unit; no safe boundary ⇒ fail wake. Never a team admin or service account as substitute reader.
3. Build fresh `home`/`work` from admitted entries; excluded `MEMORY.md`/`USER.md` → separately reauthorized earlier version or empty file. Sign new canonical view manifest (agent, wake, epoch, expiry, source generation+digest, filter version, exclusion-record digest, output sizes/digests); exclusion record stays in hub.
4. Wake-only handles (§8.11), rechecked before first byte; stale ⇒ denied, never redirected. GET does not consume (resume, ranges in window, no renewal). Init verifies signed binding and digests before unpacking.

### 8.4.6 What cannot be revoked

Revocation stops future reuse, not past reads or copies; UI says so.

## 8.5 Team-agent private working state `ta:` (closes B03)

- `ctx = hash(agent_id, principal, scope)`, id `ctx_<hash(agent_id, principal, scope)>`, per conversation, task run or delegated call; items tagged `ctx:<ctx>`.
- Team-agent turn gets exactly one `ta:` bank, never served to another user/context; adapters reject other `ta:` banks or filters lacking `ctx:<ctx>` before contacting provider. Admins see opaque ids/bytes only.
- Only path to `t:`: reviewed proposal. Context TTL 30 days (`memory.taContextTtl`); departure deletes ≤ 15 min. Oban reconciles owners against IdP even without activity/SCIM: poll ≤ 10 min, suppress ≤ 5 min more; outage ⇒ deny reuse at once, alert on missed deadline.
- One Engine session per caller context; caches, prompts, summaries, checkpoints, views, files bound to it. Team shell disabled. No private home/work tree across callers; unprovable clean boundary ⇒ withhold next turn.

## 8.6 Single steward and proposals

### 8.6.1 The steward

- One per team, assigned by team admin, in team's IdP group. None ⇒ `steward_unassigned`; proposals wait, expiry runs.
- Reviewer: steward; team admin if proposer is steward; distinct platform admin only if both offices coincide; no further fallback. Needs current team membership, project and evidence rights, scoped `memory.approve`. Self-decision ⇒ `self_approval_forbidden`.
- Reviewer recomputed at commit under assignment and proposal-version fences; former reviewer loses access at once.

### 8.6.2 Proposal lifecycle

- States `submitted`/`in_review`/`rebase_needed`/`published`/`rejected` (reason ≥ 10 chars)/`withdrawn`/`expired` (14 days, `memory.proposalTtl`). Record: `target`, `base_version`, `value` (≤ 2,000 chars), `kind`, `sources`, source ACL, `taint`, `pii_findings`, `similar_items` (≤ 5).
- Approve (`…:approve`): `in_review` and `base_version = expected_version = current` ⇒ writes `expected_version + 1`; else `precondition_failed`, `rebase_needed`.
- Consent: human proposer's explicit release, bound in provenance to proposal version, excerpt digest, sources, audience, released conditions; agent submissions wait for `:consent`. Only proposer's own container `user:`/`ctx:` restrictions releasable. Publish rechecks consent, needs `acl_widening_confirmed: true`; `pii`, foreign team or upstream conditions unmet by any target member ⇒ `acl_widening_denied`.
- Each `t:` version keeps versioned provenance, inherited `src:`/`group:` tags, adds `team:<team>`. Sanitized replacement = new proposal with independent permitted sources.
- Edit (`PATCH …/{proposal_id}`)/rebase CAS `proposal_version` and target head, invalidate decisions and consent, rerun checks, need fresh consent. Every transition audited. Commit in one hub transaction before adapter retain; unpublished proposals never recalled.

### 8.6.3 Before/after visibility (B03 test)

Before decision and after rejection B sees nothing; after publish B recalls exactly version *n*, cited.

## 8.7 Recall, budget and ranking

- Cap 1,600 tokens (personal 600, team 600, organisation 400); nothing relevant costs 0. Team recall only if task scope or agent profile includes it. `reflect`: adapter support + explicit tool call.
- Rank governed > learned, team > personal on team topics, then relevance, recency. Citations `memory://t/<team>/<item>@<version>`, `knowledge://<domain>/<page>@<version>`.
- p95 ≤ 300 ms; after 800 ms skip (`memory.recall_skipped`); recall never fails a turn. Recalled tainted items taint the turn.

## 8.8 Memory API

Mutations carry `Kumoren-Hub-Epoch`/`Kumoren-Session-Epoch`; retain, propose, forget call `mutations:authorize`. Session mutations take `Idempotency-Key`. Auth = session unless noted; every endpoint may return `forbidden`. `memory_unavailable` 503 `after`; `acl_widening_denied` 403; `steward_unassigned` 409.

- `POST /v1/memory:recall` (turn token): `query`, `step_seq`, `banks` ⊆ claim → `hits` (text, `memory_id`, bank, version, citation, tags digest), `tokens_used`; `token_expired`, `memory_unavailable`.
- `POST /v1/memory:retain` (turn token, `Idempotency-Key: <turn_id>:<step_seq>`): `items` (text, kind, `source_ref`), `context_tags` → `memory_ids`; `stale_epoch`, `invalid_request`, `memory_unavailable`.
- `POST /v1/memory/proposals` (turn token, no agent consent): `target`, `base_version`, `value`, `kind`, `sources` → `proposal_id`; `stale_epoch`.
- `POST /v1/memory/files:mirror` (turn token): `file` (`MEMORY.md`/`USER.md`), digest, `context_tags` → 200; protected (§8.4.3) ⇒ `forbidden`.
- `GET /api/v1/memory/facts?bank=&q=&after=` → facts with provenance; `memory_unavailable`. Screen 13 uses `GET /api/v1/memory/facts?bank=u:{user}&q=&after=`.
- `PUT /api/v1/memory/facts/{memory_id}`: `value`, `expected_version` → new `memory_id`; `precondition_failed`.
- `POST /api/v1/memory/facts/{memory_id}:forget` → tombstone, `undo_until`; `memory_unavailable`.
- `POST /api/v1/memory/facts/{memory_id}:restore`: `expected_version` → new version; `not_found`, `precondition_failed`, `memory_unavailable`.
- `POST /api/v1/memory/proposals`: proposal fields, optional release (§8.6.2) → `proposal_id`.
- `GET /api/v1/memory/proposals?team_id=&state=&after=` → reviewer queue or own proposals (screen 13: `GET /api/v1/memory/proposals?state=&after=`).
- `GET /api/v1/memory/proposals/{proposal_id}` (reviewer/proposer, per-field filter) → proposal, diff, source vs target ACL, similar items; `not_found`.
- `POST /api/v1/memory/proposals/{proposal_id}:rebase` (proposer/reviewer): `proposal_version`, `base_version` → new `proposal_version`; `precondition_failed`.
- `POST /api/v1/memory/proposals/{proposal_id}:open` (reviewer): consented `proposal_version` → `in_review`; `precondition_failed`.
- `PATCH /api/v1/memory/proposals/{proposal_id}` (reviewer): `value`, `proposal_version`, `expected_version` → new `proposal_version`; `precondition_failed`, `invalid_request`.
- `POST /api/v1/memory/proposals/{proposal_id}:consent` (proposer): release binding → receipt; `precondition_failed`.
- `POST /api/v1/memory/proposals/{proposal_id}:approve` (reviewer): `expected_version`, `proposal_version`, `acl_widening_confirmed`, optional narrowing tags → published version; `self_approval_forbidden`, `precondition_failed`, `acl_widening_denied`, `steward_unassigned`.
- `POST /api/v1/memory/proposals/{proposal_id}:reject` (reviewer): `proposal_version`, `reason`; `invalid_request`, `precondition_failed`. `POST /api/v1/memory/proposals/{proposal_id}:withdraw` (proposer) → state.
- `GET /api/v1/memory/contexts?agent_id=` → caller's own `ta:` contexts (size, last use); `DELETE /api/v1/memory/contexts/{ctx_id}` → 202; `POST /api/v1/me/export`: `include` → `export_id`; `DELETE /api/v1/me/data` (`confirm`, re-authentication) → erase job id.

## 8.9 Conflicts, staleness and supersession

- Background consolidation disabled; consolidation, retain, reflect inference only on an approved route under a sublimit of the single root reservation ([§10](10-models-and-compute.md)).
- Personal corrections supersede; agent-detected contradiction shows both facts marked "conflict". Only steward supersedes `t:`; superseded versions never recalled.
- Gotchas expire after 30 days unless pinned. `review_at` due ⇒ still recalled, ranked below non-due, expired 30 days later. Competing publications serialize by target CAS.

## 8.10 Forget, deletion and erasure

- Forget (`POST …/facts/{id}:forget`; person `u:`, caller `ta:`): hidden at once; undo 24 h (`memory.forgetUndoWindow`) only via `:restore`; purge, cascading to derived observations, ≤ 24 h + 1 h.
- Delete caller context (`DELETE …/{ctx_id}`; caller, or hub on expiry/departure): scoped delete, sessions with that `ctx:` dropped at next restore; ≤ 15 min.
- Retire team item (steward): `valid_until` = now, not recalled, kept in history; immediate. Delete team item (steward + team admin): all versions, dependent pages invalidated; ≤ 1 h.
- Leave team (IdP): team banks leave next token ≤ 30 s (heartbeat); person's `ta:` contexts deleted ≤ 15 min; `team:<t>` items hidden (not deleted) from own `u:` recall.
- Erasure (person; platform admin on request) ≤ 24 h, backups age out per `backup.retention`: `u:`, all `ta:`, snapshots, conversations, sourced documents, exports, Git, search deleted; published proposals → "former member"; audit content-free; no steward exception; no forget undo during erasure.
- Logical tombstone before acknowledging; block reads, derivatives, queued retains at once. ID-only suppression record survives provenance deletion, applied to restored/imported data. Never edit backups; expired current object is no proof of purge.
- Only hub uses S3. Report erasure only after an empty version listing; probe write/overwrite/history/delete only under a disposable test prefix.
- `:restore` locks tombstone, rechecks deadline, owner, context, sources, erasure; creates one new version, never revives descendants; serialized with purge and erasure. PITR/replay never extend the deadline.

## 8.11 Export

- Archive: conversations, snapshots, files, `u:` facts, own `ta:`, proposals, artifacts, skill pins; only items readable at export and delivery; after team departure independent personal facts only. Encrypted, deleted after seven days; hub handles only, never S3 URLs.
- Protected reads (exports, bundles, restores, job I/O): handle bound to caller, purpose, object version; recheck before every GET, retry, range; stream `Cache-Control: no-store`, never redirect; recheck at chunks, abort on loss. Jobs present `job:<job_id>`. Revocation ⇒ zero bytes.
- Needs `data.export` (personal) or `memory.export` (bank); erasure `data.erase`; foreign bank export also `memory.read_foreign` break-glass.

## 8.12 Organisation knowledge layer

- Platform admin assigns domain owner; owner assigns one human steward; distinct reviewer required; absent/revoked/conflicted ⇒ publication blocked. Team work enters a domain as draft.
- Page states `draft`/`in_review`/`published` (≤ 1 version)/`superseded`/`audit_only` (history, never recalled)/`archived`. Drafts visible only to owners and assigned reviewers, never recalled. Missing/deleted/forbidden cited version ⇒ omit it and dependents uniformly.

### Platform Knowledge Layer — K01–K07

- Hub contract, not a skill. Scopes private (`u:`/`ta:`), project (team + project membership), team, organisation; no implicit upward read; cross-scope publication needs reviewed proposal, keeps all source restrictions.
- Page audience = (domain reader OR named agent) AND scope and delegated authority AND all §8.4 source conditions, in `acl_digest`.
- PostgreSQL holds `(scope, domain, schema_version)`; edges indexed `(scope, from, type, to)`, `(scope, to, type, from)`. Schema change: owner approval, typed diff, shadow migration; stale writers rejected; rollback only after replay and ACL validation, else fence.
- Connectors: idempotent replay; conflicting digests quarantined; stale epoch/watermark rejected by CAS; identical bytes in newer revision still advance provenance; epoch advanced and affected claims denied first. Removals accumulate under domain lock across connectors and syncs; > 75 % of verified baseline refused until owner reconciles. Conflicts flagged until steward resolves; missing freshness proof fails closed.
- Publish: push to Git staging, verify readback (commit, path, blob ID, digest); one hub transaction CASes heads, writes indexing outbox; failed CAS leaves invisible orphan. Projection monotonic by head generation; until indexed, exact lookup or report incomplete, never older answer. Lint on change and nightly.

#### Knowledge v1 operation registry

Sole definition of HTTP (`POST /api/v1/knowledge/{operation}`) and MCP (`knowledge.<operation>`) discovery; both transports unless noted.

- `knowledge.read`: `list_domains` (scope → domains, schema versions); `get` (ID, version → object, evidence); `search` (query → ranked hits); `neighbors`/`impact` (ID, direction, types → edges/bounded subgraph); `history`/`usage` (ID → versions, diffs/visible usages).
- `knowledge.draft`: `create_draft` (body, evidence, audience → draft, never activation). Both actions: `submit_feedback` (version, comment → receipt).
- `knowledge.publish`, HTTP session only: `review` (draft → `in_review`, pinned digest); `publish` = `POST /api/v1/knowledge/pages/{id}:publish` (reviewed draft → new head); `restore`/`audit_only` (version → new head/history-only).
- Discovery filtered by grants, grants no object access; every call intersects principal, client, agent, delegation.
- Writes bind idempotency key, scope, payload digest, expected base version. Publish/restore/audit-only need fresh human reviewer step-up, consumed once at CAS; agent, PAT, delegated calls rejected. Restore never redirects old citations. Feedback hub-only, reviewer-only, never recalled.
- Reads bind scope, as-of, opaque cursor to caller and snapshot; no raw revision/offsets. Lexical + embedding fused by reciprocal rank, ties by stable ID; no prefilter ⇒ scoped SQL lexical only. Missing = forbidden in appearance. Deletion tombstones first, then removes edges, vectors, copies.
- Traversal limits: 4 hops, 500 nodes, 2,000 authorized edges (2,000 examined), 1 MiB, 500 ms end-to-end.

## 8.13 Screens

Screens 13 (memory), 14 (steward queue), 15 (knowledge).

## 8.14 Failure modes

- Service down: recall per §8.7; retain queued in Oban by `Idempotency-Key`, retried only on original adapter after fresh authorization, reported pending, never saved.
- Validator extension missing/older ⇒ no memory requests, postflight fails. Unsigned request to Hindsight ⇒ refused, logged, alert. Adapter lacking required controls rejected at startup.
- Connector/IdP down ⇒ deny affected writes, hide items and derivatives. Protected write denied before file/tool access.
- Publish failure ⇒ no retain; after commit retry only winning version. Backup restore/redelivery ⇒ deny head and §13.8.3 replay barrier first.
- Steward revoked mid-review ⇒ `steward_unassigned` on publish. Interrupted erasure resumes by idempotent step; crash tested after each step.

## 8.15 Acceptance

1. B03 personal: §8.6.3; B recalls *n* cited `t:<team>@n`, nothing from A's `u:`.
2. B03 team agent: forged A `ta:` in B's turn denied before any provider call; A→B→A with restart, wake, delegate: no cross-context marker, no team shell; parallel calls with retries keep markers apart, no second execution; idle member removed without SCIM suppressed by deadline.
3. Retain into `t:` with any credential type ⇒ `forbidden`.
4. B04: after group removal recall returns no fact derived from team document, no compressed summary.
5. AT-B04: after team revoke, session, summary, marker absent, also in captured hub-to-init stream; tampered generation rejected; GET/retry/range after revocation return no bytes; unavailable source excluded or fails closed.
6. Inseparable compression ⇒ `no_persist`, zero compressor calls/writes; `/work` write-then-forward sends nothing.
7. Every item has non-empty `acl_tags`; untagged write ⇒ `invalid_request`.
8. Foreign-team source ⇒ `acl_widening_denied`; B removed from source group (not team) sees nothing in search, recall, history, export, restore, also with source down and warm cache; two pre-revocation handles yield zero bytes.
9. Stale `expected_version` ⇒ `precondition_failed`, `rebase_needed`; v5 only with `expected_version=4`; racing approvals commit once; switched-out reviewer denied; substitutes per §8.6.1.
10. Forget hides at once; undo creates one version; PITR inside undo exposes nothing; undo-vs-erasure race safe; physical deletion checked.
11. Erasure leaves nothing searchable, also after steward retention attempts and old Git/adapter backup restore.
12. Export denied after revocation; revoke between wake chunks terminates download.
13. Cumulative removal > 75 % refused. 14. Service stopped: turns complete. 15. Protected-turn pilot gate ([ADR-0019 §9](../adr/0019-review-items-and-v1-guards.md#9-stateless-chat-pod-only-for-code-rejected)).

- KL-1: changed source ingested twice: B finds fact and proof, C (no source rights) no edge/fragment/count; revocation via API, MCP, after restore discloses nothing; old index events never regress proof; removal 60 % then 60 % of remainder: second blocked; failed Git push leaves no dangling head; discovery matches registry; delegated publish/restore and reused step-up denied.
- KL-2: fresh agent's `impact` (`depends_on` mart → models → collections → experiments) identical over HTTP and MCP on one snapshot, matching fixture (diamond, cycle, removed edge); never certifies global absence.
- KL-3: one snapshot, ACL before expansion, §8.12 limits; identical results with/without 2,000 hidden edges; physical exhaustion fails closed. Before G1: 20 clients, 100k objects, 1M edges, 50k-degree hub, p95 ≤ 500 ms, zero leaks. Derived graph index only after repeat failure on tuned PostgreSQL and a new ADR; PostgreSQL stays authority.

### Shared adapter contract tests

On Hindsight and every candidate adapter before enabling: round-trip, retry, isolation, project rights, no banks/`reflect`, interrupted calls, [§13.12](13-operations-and-recovery.md#1312-acceptance). Pass: empty service gets no copy/redirect; history, checkpoints, task state intact; zero provider calls for forged bank, missing tenant, stale group; direct unauthenticated and background access fail; no hidden model traffic/charge, maximum held on unknown cost; out-of-scope hit revoked before render matches empty control; below-threshold hits add zero tokens. A test double cannot establish production isolation.

## 8.16 Decision records

ADR-0024, 0020, 0023, 0028, 0022, 0019, 0035.
