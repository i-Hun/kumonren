# 8. Memory and knowledge

## 8.1 Building blocks and provenance

Inventory: [§3.2](03-components.md#32-full-provenance-table); hub module `kumoren/memory`. Agent pods never reach a memory service; every read and write goes through the hub.

### 8.1.1 Typed Gleam port (KUM-MEMORY-PORT)

- Memory has one path: the M03 `MemoryPort` adapter calls M01 Hindsight (its API, not its database) through the M02 tenant and validator extensions. No second engine, vector index or fallback store stands behind the port.
- Operations: recall/get/list/export, retain/correct/invalidate, delete (cascades to derived content). Results distinguish denial, missing, version conflict, unavailable.
- Banks and `reflect` are optional; without banks enforce equal isolation or reject the adapter.
- Switching adapters migrates nothing. The hub derives bank and filters from the principal; client-selected tenants are rejected; unscoped background extraction is disabled.

## 8.2 Levels, carriers and banks

- Levels: personal, team, organisation. `KUMOREN_HOME` files travel in the `home` snapshot; `state.db` is a disposable cache.

| Bank | Written by | Read by |
|---|---|---|
| `u:<user>` | the person's agent, the person | that person only |
| `ta:<agent>/<ctx>` | team agent in that caller context | same context, the caller |
| `t:<team>` | the hub only, after review (§8.6) | members' and team agents, by ACL |
| `o:<domain>` | connectors | everyone, by source ACL |
| `o-pages` | hub on steward publish | authorized readers |

- Project items need `t:<team>` and `project:<id>` access; team membership alone grants none.
- Banks come from the turn-token claim `mem` ([§4.8](04-planes-and-contracts.md#48-gateway-api-and-turn-token)), each with its operations (`read`, `retain`, `propose`); the Engine selects only within it, never an arbitrary bank ID. Unknown bank ⇒ `not_found`, no fallback.

## 8.3 Provenance record

- Every item has a hub record (RLS): `memory_id` (`mem_<uuidv7>`), `bank`, `kind` (`fact`, `observation`, `document`, `decision`, `convention`, `snippet`, `page_version`, `proposal`), `source_kind` (`turn`, `tool_result`, `document_upload`, `connector`, `proposal`, `compression`, `correction`), `source_ref`, `principal`, `agent_id`, `turn_id`, `chain_id`, `call_id`, `acl_tags`, `acl_digest`, `taint`, `derived_from`, `confidence`, `version`, `valid_until`, `superseded_by`, `review_at` (default 180 days), `created_at`, `forgotten_at`.
- The adapter binds hub ID and version to each stored item; missing or mismatched binding ⇒ reject; provider metadata is not authority.
- Append-only: a correction (`PUT …/facts/{memory_id}`) is a new item (`source_kind: correction`, `derived_from` the old). Deleted only by §8.10; audit keeps a content-free entry.

## 8.4 ACL model and derived data (closes B04)

### 8.4.1 ACL tags

- Tags `user:<usr>`, `team:<team>`, `project:<id>`, `group:<idp-group>`, `src:<system>:<object>` (checked live via the connector), `ctx:<caller-context>`, `pii`, `audience:<policy-version>`. A reader must satisfy every tag. Empty tag set ⇒ `invalid_request`.

### 8.4.2 Derivation rule

- A derived item's tags are the union of its inputs' tags, computed by the hub. Session and memory files: Engine supplies `KUMOREN_HOME/kumoren/acl.json`, hub checks coverage and adds its lineage. Only a consented §8.6.2 excerpt is released.

### 8.4.3 Context tag set and protected context

- Turn context tag set = union of everything in the context; Engine reports it per step in `step.finished`; hub recomputes and unions with the Engine's set, never picks the larger. Unresolved inputs block use and persistence.
- Protected = tag set narrower than the target carrier's default audience (personal agent: any tag beyond `user:<self>`).
- Protected context never writes to unmanaged files (`MEMORY.md`, `USER.md`, skills, `/work`); stage changes separately, discard unsafe ones before commit and audit the rejection.
- Protected context never auto-retains into a bank whose readers are wider than the tag set; auto-retain into `u:` is allowed only with the full context tag set attached.
- Inseparable mixed input ⇒ isolated `no_persist` session. Tainted turns never retain automatically; a tainted item reaches `u:` only by explicit user action ("remember this").

### 8.4.4 Checked at every reuse

- Every read, write, recall, export and restore rechecks current rights and lineage; missing lineage or authority denies the item and descendants. No hidden counts, snippets or edges. Apply the [§13.6.6 deny gate](13-operations-and-recovery.md#1366-deny-journal-and-protected-head).

### 8.4.5 Restore

- Only a trusted hub filter reads original snapshots. No pod (incl. `restore`), browser or job gets original archives, storage credentials, original handles or excluded bytes.

1. Pin agent, wake, epoch, head `(generation, manifest_sha256)`; verify signature, digests, sizes, safe paths, signed entry index. Reject invalid signatures, ambiguous paths, unindexed entries, inconsistent digests.
2. Per entry resolve original principal and caller context; apply §8.4.4; exclude denied/unknown entries and descendants. Inseparable dependencies ⇒ withhold the unit; no safe boundary ⇒ fail the wake. Never use a team admin or service account as substitute reader.
3. Build fresh `home`/`work` from admitted entries only; replace excluded `MEMORY.md`/`USER.md` only with a separately reauthorized earlier version or an empty file. Sign a new canonical view manifest (agent, wake, epoch, expiry, source generation and digest, filter version, exclusion-record digest, output sizes and digests); the exclusion record stays in the hub.
4. Wake-only handles to the view, per §8.11; recheck before the first byte. Stale handle denied, never redirected. A GET does not consume a handle (resume and ranges in the window, no renewal). Init verifies the signed binding and digests before unpacking.

### 8.4.6 What cannot be revoked

- Revocation stops future reuse, not what people already read or copied; the UI says so.

## 8.5 Team-agent private working state `ta:` (closes B03)

- `ctx = hash(agent_id, principal, scope)`, id `ctx_<hash(agent_id, principal, scope)>`, per conversation, task run or delegated call; every item tagged `ctx:<ctx>`.
- A team-agent turn gets exactly one `ta:` bank; never served to another user or context. Each adapter rejects any other `ta:` bank or a tag filter without `ctx:<ctx>` before contacting the provider. Admins see opaque ids and bytes only.
- Only path to `t:` is a reviewed proposal. Context TTL 30 days (`memory.taContextTtl`); departure deletes within 15 min. Oban reconciles context owners against the IdP even without activity or SCIM: poll ≤ 10 min, ≤ 5 min more for suppression; on outage deny reuse at once and alert on a missed deadline.
- One Engine session per caller context; caches, prompts, summaries, checkpoints, views and files bound to it. Team shell disabled. Never reuse a private home or work tree across callers; unprovable clean boundary ⇒ withhold the next turn.

## 8.6 Single steward and proposals

### 8.6.1 The steward

- One steward per team, assigned by team admin; must be in the team's IdP group. None ⇒ `steward_unassigned`; proposals wait and their expiry clock keeps running.
- Reviewer = steward, or team admin if the proposer is the steward; only if both offices coincide, a distinct platform admin. Each needs current team membership, project and evidence rights and scoped `memory.approve`. No further fallback. Self-decision ⇒ `self_approval_forbidden`.
- Recompute the reviewer at commit under assignment and proposal-version fences; a former reviewer loses access immediately.

### 8.6.2 Proposal lifecycle

- States `submitted`, `in_review`, `rebase_needed`, `published`, `rejected` (reason ≥ 10 chars), `withdrawn`, `expired` (14 days, `memory.proposalTtl`).
- Record: `target`, `base_version`, `value` (≤ 2,000 chars), `kind`, `sources`, source ACL, `taint`, `pii_findings`, `similar_items` (≤ 5).
- Approve (`…:approve`) needs `base_version = expected_version = current` and `in_review`; writes `expected_version + 1`; else `precondition_failed` and `rebase_needed`.
- Consent: the human proposer's explicit release, bound in provenance to proposal version, excerpt digest, sources, audience and released conditions; agent submissions wait for `:consent`. Only the proposer's own container `user:`/`ctx:` restrictions may be released. Publish rechecks consent and requires `acl_widening_confirmed: true`; `pii`, foreign team or upstream conditions unmet by any target member ⇒ `acl_widening_denied`.
- Each `t:` version keeps versioned provenance and inherited `src:`/`group:` tags, adds `team:<team>`. A sanitized replacement needs a new proposal with independent permitted sources.
- Edit (`PATCH …/{proposal_id}`)/rebase CAS `proposal_version` and target head, invalidate decisions and consent, rerun checks, require fresh consent. Every transition is an audit event.
- Commit in one hub transaction before adapter retain. Unpublished proposals are never recalled.

### 8.6.3 Before/after visibility (B03 test)

- Before decision and after rejection B sees nothing; after publish B recalls exactly version *n* with citation.

## 8.7 Recall, budget and ranking

- Cap 1,600 tokens (personal 600, team 600, organisation 400); nothing relevant costs 0. Team recall only when task scope or agent profile includes it. `reflect` needs adapter support and an explicit tool call.
- Rank governed above learned, team above personal for team topics, then relevance, recency. Hits carry citations `memory://t/<team>/<item>@<version>`, `knowledge://<domain>/<page>@<version>`.
- p95 ≤ 300 ms; after 800 ms skip with `memory.recall_skipped`. Recalled tainted items taint the turn.

## 8.8 Memory API

- Mutations carry `Kumoren-Hub-Epoch`/`Kumoren-Session-Epoch`; retain, propose, forget call `mutations:authorize`.

| Endpoint | Auth | Request → response | Errors |
|---|---|---|---|
| `POST /v1/memory:recall` | turn token | `query`, `step_seq`, `banks` ⊆ claim → `hits` (text, `memory_id`, bank, version, citation, tags digest), `tokens_used` | `token_expired`, `forbidden`, `memory_unavailable` |
| `POST /v1/memory:retain` | turn token, `Idempotency-Key: <turn_id>:<step_seq>` | `items` (text, kind, `source_ref`), `context_tags` → `memory_ids` | `stale_epoch`, `forbidden`, `invalid_request`, `memory_unavailable` |
| `POST /v1/memory/proposals` (no agent consent) | turn token | `target`, `base_version`, `value`, `kind`, `sources` → `proposal_id` | `forbidden`, `stale_epoch` |
| `POST /v1/memory/files:mirror` | turn token | `file` (`MEMORY.md`/`USER.md`), digest, `context_tags` → 200 | `forbidden` (protected, §8.4.3) |
| `GET /api/v1/memory/facts?bank=&q=&after=` | session | facts with provenance | `forbidden`, `memory_unavailable` |
| `PUT /api/v1/memory/facts/{memory_id}` | session | `value`, `expected_version` → new `memory_id` | `precondition_failed`, `forbidden` |
| `POST /api/v1/memory/facts/{memory_id}:forget` | session | → tombstone, `undo_until` | `forbidden`, `memory_unavailable` |
| `POST /api/v1/memory/facts/{memory_id}:restore` | session | `expected_version` → new version | `not_found`, `forbidden`, `precondition_failed`, `memory_unavailable` |
| `POST /api/v1/memory/proposals` | session | proposal fields, optional release (§8.6.2) → `proposal_id` | `forbidden` |
| `GET /api/v1/memory/proposals?team_id=&state=&after=` | session | reviewer queue or own proposals | `forbidden` |
| `GET /api/v1/memory/proposals/{proposal_id}` | reviewer or proposer (per-field filter) | proposal, diff, source vs target ACL, similar items | `forbidden`, `not_found` |
| `POST /api/v1/memory/proposals/{proposal_id}:rebase` | proposer or reviewer | `proposal_version`, `base_version` → new `proposal_version` | `forbidden`, `precondition_failed` |
| `POST /api/v1/memory/proposals/{proposal_id}:open` | reviewer | consented `proposal_version` → `in_review` | `forbidden`, `precondition_failed` |
| `PATCH /api/v1/memory/proposals/{proposal_id}` | reviewer | `value`, `proposal_version`, `expected_version` → new `proposal_version` | `forbidden`, `precondition_failed`, `invalid_request` |
| `POST /api/v1/memory/proposals/{proposal_id}:consent` | proposer | release binding → receipt | `forbidden`, `precondition_failed` |
| `POST /api/v1/memory/proposals/{proposal_id}:approve` | reviewer | `expected_version`, `proposal_version`, `acl_widening_confirmed`, optional narrowing tags → published version | `forbidden`, `self_approval_forbidden`, `precondition_failed`, `acl_widening_denied`, `steward_unassigned` |
| `POST /api/v1/memory/proposals/{proposal_id}:reject` | reviewer | `proposal_version`, `reason` | `forbidden`, `invalid_request`, `precondition_failed` |
| `POST /api/v1/memory/proposals/{proposal_id}:withdraw` | proposer | → state | `forbidden` |
| `GET /api/v1/memory/contexts?agent_id=` | session | caller's own `ta:` contexts (size, last use) | `forbidden` |
| `DELETE /api/v1/memory/contexts/{ctx_id}` | session | → 202 | `forbidden` |
| `POST /api/v1/me/export` | session | `include` → `export_id` | `forbidden` |
| `DELETE /api/v1/me/data` (`confirm`) | session + re-authentication | → erase job id | `forbidden` |

- Session mutations take `Idempotency-Key`. Screen 13 also uses `GET /api/v1/memory/facts?bank=u:{user}&q=&after=` and `GET /api/v1/memory/proposals?state=&after=` (own proposals).
- Errors: `memory_unavailable` 503 `after`; `acl_widening_denied` 403; `steward_unassigned` 409. Recall never fails a turn.

## 8.9 Conflicts, staleness and supersession

- Background consolidation disabled; consolidation, retain and reflect inference only on an approved route under a sublimit of the single root reservation ([§10](10-models-and-compute.md)).
- Personal corrections supersede; an agent-detected contradiction shows two facts with a "conflict" marker. Only the steward supersedes `t:`. Superseded versions are never recalled.
- Gotchas expire after 30 days unless pinned; `review_at` due ⇒ still recalled, ranked below non-due items; expired 30 days later. Competing publications serialize by target CAS.

## 8.10 Forget, deletion and erasure

| Action | Who | Effect | Time |
|---|---|---|---|
| Forget (`POST …/facts/{id}:forget`) | person (`u:`), caller (`ta:`) | hidden at once; undo 24 h (`memory.forgetUndoWindow`) only via `:restore`; purge cascades to derived observations | purge ≤ 24 h + 1 h |
| Delete caller context (`DELETE …/{ctx_id}`) | caller; hub on expiry/departure | scoped delete; sessions with that `ctx:` dropped at next restore | ≤ 15 min |
| Retire team item | steward | `valid_until` = now; not recalled; kept in history | immediate |
| Delete team item | steward with team admin | all versions; invalidate dependent pages | ≤ 1 h |
| Leave team | IdP | team banks leave the next token; person's `ta:` contexts deleted; `team:<t>` items hidden (not deleted) from own `u:` recall | ≤ 30 s (heartbeat); deletion ≤ 15 min |
| Erasure | person; platform admin on request | `u:`, all `ta:`, snapshots, conversations, sourced documents, exports deleted; published proposals "former member"; audit without content | ≤ 24 h; backups age out per `backup.retention` |

- No forget undo during erasure. Erasure covers all scopes incl. `ta:`, Git and search; no steward exception.
- Publish a logical tombstone before acknowledging; block reads, derivatives and queued retains at once. Keep an ID-only suppression record after provenance deletion, applied to restored and imported data. Never edit backups or count an expired current object as proof of purge.
- Only the hub uses S3. Verify an empty version listing before reporting erasure; probe write/overwrite/history/delete only under a disposable test prefix.
- `:restore` locks the tombstone, rechecks deadline, owner, context, sources and erasure; creates one new version, never revives descendants; serialized with purge and erasure. Neither PITR nor replay extends the deadline.

## 8.11 Export

- Archive: conversations, snapshots, files, `u:` facts, own `ta:`, proposals, artifacts, skill pins. Only items readable at export and delivery; after team departure export independent personal facts, never team-derived ones. Encrypted, deleted after seven days; hub handles only, never S3 URLs.
- Protected reads (exports, bundles, restores, job I/O): handle bound to caller, purpose, object version; recheck before every GET, retry, range; stream with `Cache-Control: no-store`, never redirect; recheck at chunks, abort on loss. Jobs present `job:<job_id>`. Revocation ⇒ zero bytes.
- Needs `data.export` (personal) or `memory.export` (bank); erasure `data.erase`; foreign bank export also `memory.read_foreign` break-glass.

## 8.12 Organisation knowledge layer

- Domains: platform admin assigns owner; owner assigns one human steward. Distinct reviewer required; absent/revoked/conflicted ⇒ publication blocked. Team work enters a domain as a draft.
- Page states `draft`, `in_review`, `published` (≤ 1 version), `superseded`, `audit_only` (history, never recalled), `archived`. Drafts visible to owners and assigned reviewers only, never recalled. Missing/deleted/forbidden cited version ⇒ omit it and dependents uniformly.

### Platform Knowledge Layer — K01–K07

- Hub contract, not a skill. Four scopes: private (`u:`/`ta:`), project (needs team and project membership), team, organisation. No implicit upward read; cross-scope publication needs a reviewed proposal and keeps all source restrictions.
- Page audience = (domain reader OR named agent) AND scope and delegated authority AND all §8.4 source conditions; carried in `acl_digest`.
- PostgreSQL holds `(scope, domain, schema_version)`; edges indexed `(scope, from, type, to)` and `(scope, to, type, from)`.
- Schema changes need owner approval, typed diff and shadow migration; stale writers rejected; roll back only after replay and ACL validation, else fence.
- Connector envelope: idempotent replay, conflicting digests quarantined, stale epoch/watermark rejected by CAS; identical bytes in a newer revision still advance provenance. First advance the epoch and deny affected claims. Removals accumulate under the domain lock across connectors and syncs; above 75 % of the verified baseline refused until owner reconciliation. Conflicts stay flagged until steward resolution; missing freshness proof fails closed.
- Publish: push to Git staging and verify readback by commit, path, blob ID, digest; then one hub transaction CASes heads and writes the indexing outbox; failed CAS leaves an invisible orphan. Projection applies monotonically by head generation; until indexed use exact lookup or report incomplete, never an older answer. Lint on change and nightly.

#### Knowledge v1 operation registry

- This table alone defines HTTP (`POST /api/v1/knowledge/{operation}`) and MCP (`knowledge.<operation>`) discovery.

| Operation | Transport | Action | Input → result |
|---|---|---|---|
| `list_domains` | both | `knowledge.read` | scope → domains, schema versions |
| `get` | both | `knowledge.read` | ID, version → object, evidence |
| `search` | both | `knowledge.read` | query → ranked hits |
| `neighbors` / `impact` | both | `knowledge.read` | ID, direction, types → edges / bounded subgraph |
| `history` / `usage` | both | `knowledge.read` | ID → versions, diffs / visible usages |
| `create_draft` | both | `knowledge.draft` | body, evidence, audience → draft, never activation |
| `submit_feedback` | both | `knowledge.read` + `knowledge.draft` | version, comment → receipt |
| `review` | HTTP session | `knowledge.publish` | draft → `in_review`, pinned digest |
| `publish` | `POST /api/v1/knowledge/pages/{id}:publish` | `knowledge.publish` | reviewed draft → new head |
| `restore` / `audit_only` | HTTP session | `knowledge.publish` | version → new head / history-only |

- Discovery filtered by grants, grants no object access; every call intersects principal, client, agent and delegation.
- Writes bind idempotency key, scope, payload digest, expected base version. Publish, restore, audit-only need a fresh human reviewer step-up, consumed once at CAS; agent, PAT and delegated calls rejected. Restore never redirects old citations. Feedback stays in the hub, reviewer-only, never recalled.
- Reads bind scope, as-of and opaque cursor to caller and snapshot; no raw revision or offsets. Fuse lexical and embedding by reciprocal rank, tie by stable ID; no prefilter ⇒ scoped SQL lexical only. Missing and forbidden look alike. Deletion tombstones first, then removes edges, vectors and copies.
- Traversal limits: 4 hops, 500 nodes, 2,000 authorized edges (2,000 examined), 1 MiB, 500 ms end-to-end deadline.

## 8.13 Screens

Screens 13 (memory), 14 (steward queue), 15 (knowledge).

## 8.14 Failure modes

- Service down: recall timeout 800 ms, turns continue (`memory.recall_skipped`); retain queued in Oban by `Idempotency-Key`, retried only on the original adapter after fresh authorization, reported pending, never saved.
- Validator extension missing or older ⇒ hub sends no memory requests, postflight fails. Unsigned request to Hindsight ⇒ refused, logged, alert. Adapter lacking required controls rejected at startup.
- Connector or IdP down ⇒ deny affected writes, hide items and derivatives. Protected write ⇒ denied before file or tool access.
- Publish failure ⇒ no retain; after commit retry only the winning version. Backup restore or redelivery ⇒ deny head and §13.8.3 replay barrier first.
- Steward revoked mid-review: `steward_unassigned` on publish. Interrupted erasure resumes by idempotent step; test a crash after each step.

## 8.15 Acceptance

1. B03 personal: before decision and after reject B sees nothing; after publish B recalls exactly *n* cited `t:<team>@n`, nothing from A's `u:`.
2. B03 team agent: forged A `ta:` in B's turn denied before any provider call; A→B→A with restart, wake, delegate: no cross-context marker, no team shell; parallel calls with retries keep markers apart, no second execution; idle member removed without SCIM suppressed by the deadline.
3. Retain into `t:` with every credential type ⇒ `forbidden`.
4. B04: after group removal recall returns no fact derived from the team document, no compressed summary.
5. AT-B04: after team revoke the team session, summary and marker are absent, also from the captured hub-to-init stream; tampered generation rejected; GET, retry, range after revocation return no bytes; unavailable source excluded or fails closed.
6. Inseparable compression ⇒ `no_persist`, zero compressor calls and writes; `/work` write-then-forward sends nothing.
7. Every item has non-empty `acl_tags`; untagged write ⇒ `invalid_request`.
8. Foreign-team source ⇒ `acl_widening_denied`; B removed from source group (not team) sees nothing in search, recall, history, export, restore, also with source down and warm cache; two pre-revocation handles yield zero bytes.
9. Stale `expected_version` ⇒ `precondition_failed`, `rebase_needed`; v5 only with `expected_version=4`; racing approvals commit once; switched-out reviewer denied; substitutes per §8.6.1.
10. Forget hides at once; undo creates one version; PITR inside undo exposes nothing; undo-vs-erasure race safe; physical deletion checked.
11. Erasure leaves nothing searchable, also after steward retention attempts and old Git/adapter backup restore.
12. Export denies after revocation; revoke between wake chunks terminates the download.
13. Cumulative removal > 75 % refused. 14. Service stopped: turns complete. 15. Protected-turn pilot gate ([ADR-0019 §9](../adr/0019-review-items-and-v1-guards.md#9-stateless-chat-pod-only-for-code-rejected)).

- KL-1: changed source ingested twice: B finds fact and proof, C (no source rights) sees no edge, fragment or count; revocation via API, MCP and after restore discloses nothing; old index events never regress proof; removal 60 % then 60 % of remainder: second blocked; failed Git push leaves no dangling head; discovery matches the registry; delegated publish/restore and reused step-up denied.
- KL-2: fresh agent's `impact` (`depends_on` mart → models → collections → experiments) over HTTP and MCP identical on one snapshot, matching the fixture (diamond, cycle, removed edge); never certifies global absence.
- KL-3: one snapshot, ACL before expansion, §8.12 limits; identical results with or without 2,000 hidden edges; physical exhaustion fails closed. Before G1: 20 clients, 100k objects, 1M edges, 50k-degree hub, p95 ≤ 500 ms, zero leaks. A derived graph index only after repeat failure on tuned PostgreSQL and a new ADR; PostgreSQL stays authority.

### Shared adapter contract tests

Run on Hindsight and every candidate adapter before enabling: round-trip, retry, isolation, project rights, no banks/`reflect`, interrupted calls, and [§13.12](13-operations-and-recovery.md#1312-acceptance). Pass: empty service gets no copy or redirect, history, checkpoints and task state intact; zero provider calls for forged bank, missing tenant or stale group; direct unauthenticated and background access fail; no hidden model traffic or charge, maximum held on unknown cost; out-of-scope hit revoked before render matches an empty control; below-threshold hits add zero tokens. A test double cannot establish production isolation.

## 8.16 Decision records

ADR-0024, 0020, 0023, 0028, 0022, 0019, 0035.
