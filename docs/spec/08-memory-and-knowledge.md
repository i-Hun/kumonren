# 8. Memory and knowledge

## 8.1 Building blocks and provenance

Inventory: [§3.2](03-components.md#32-full-provenance-table). Agent pods never reach a memory service; every read and write goes through the hub.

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
- Banks come from the turn-token claim `mem` ([§4.8](04-planes-and-contracts.md#48-gateway-api-and-turn-token)); unknown bank ⇒ `not_found`, no fallback.

## 8.3 Provenance record

- Every item has a hub record (RLS): `memory_id`, `bank`, `kind`, `source_kind`, `source_ref`, `principal`, `acl_tags`, `acl_digest`, `taint`, `derived_from`, `version`, `review_at` (default 180 days).
- Append-only; deleted only by §8.10.

## 8.4 ACL model and derived data (closes B04)

### 8.4.1 ACL tags

- Tags `user:`, `team:`, `project:`, `group:`, `src:`, `ctx:`, `pii`, `audience:`. A reader must satisfy every tag. Empty tag set ⇒ `invalid_request`.

### 8.4.2 Derivation rule

- A derived item's tags are the union of its inputs' tags, computed by the hub. Only a consented §8.6.2 excerpt is released.

### 8.4.3 Context tag set and protected context

- Turn context tag set = union of everything in the context; hub recomputes and unions.
- Protected context never writes to unmanaged files (`MEMORY.md`, `USER.md`, skills, `/work`) or wider banks; inseparable mixed input ⇒ `no_persist`. Tainted turns never retain automatically.

### 8.4.4 Checked at every reuse

- Every read, write, recall, export and restore rechecks current rights and lineage; missing lineage or authority denies the item and descendants. No hidden counts, snippets or edges. Apply the [§13.6.6 deny gate](13-operations-and-recovery.md#1366-deny-journal-and-protected-head).

### 8.4.5 Restore

- Only a trusted hub filter reads original snapshots; it builds signed filtered views; excluded entries and descendants never reach the pod.

### 8.4.6 What cannot be revoked

- Revocation stops future reuse, not what people already read or copied; the UI says so.

## 8.5 Team-agent private working state `ta:` (closes B03)

- `ctx = hash(agent_id, principal, scope)` per conversation, task run or delegated call; every item tagged `ctx:<ctx>`.
- A team-agent turn gets exactly one `ta:` bank; never served to another user or context. Admins see opaque ids and bytes only.
- Only path to `t:` is a reviewed proposal. Context TTL 30 days (`memory.taContextTtl`); departure deletes within 15 min.

## 8.6 Single steward and proposals

### 8.6.1 The steward

- One steward per team, assigned by team admin. None ⇒ `steward_unassigned`.
- Reviewer = steward, or team admin if the proposer is the steward; self-decision ⇒ `self_approval_forbidden`.

### 8.6.2 Proposal lifecycle

- States `submitted`, `in_review`, `rebase_needed`, `published`, `rejected` (reason ≥ 10 chars), `withdrawn`, `expired` (14 days, `memory.proposalTtl`). Value ≤ 2,000 chars.
- Approve needs `expected_version` = current; else `precondition_failed` and `rebase_needed`. Widening to unmet conditions ⇒ `acl_widening_denied`.
- Commit in one hub transaction before adapter retain. Unpublished proposals are never recalled.

### 8.6.3 Before/after visibility (B03 test)

- Before decision and after rejection B sees nothing; after publish B recalls exactly version *n* with citation.

## 8.7 Recall, budget and ranking

- Cap 1,600 tokens (personal 600, team 600, organisation 400); nothing relevant costs 0.
- Rank governed above learned, then relevance, recency. Hits carry citations.
- p95 ≤ 300 ms; after 800 ms skip with `memory.recall_skipped`.

## 8.8 Memory API

- Runtime (turn token): `POST /v1/memory:recall`, `:retain` (`Idempotency-Key`), `/v1/memory/proposals`, `/v1/memory/files:mirror`.
- Session: `/api/v1/memory/facts…` (`:forget`, `:restore`), `/api/v1/memory/proposals…` (`:open`, `:rebase`, `:consent`, `:approve`, `:reject`, `:withdraw`), `/api/v1/memory/contexts`, `/api/v1/me/export`, `DELETE /api/v1/me/data`.
- Recall may fail `token_expired`; retain `stale_epoch`. Errors: `memory_unavailable` 503 `after`; `acl_widening_denied` 403; `steward_unassigned` 409. Recall never fails a turn.

## 8.9 Conflicts, staleness and supersession

- Personal corrections supersede; only the steward supersedes `t:`. Superseded versions are never recalled.
- Gotchas expire after 30 days; `review_at` due then expired 30 days later.

## 8.10 Forget, deletion and erasure

- Forget: hidden immediately; undo 24 h (`memory.forgetUndoWindow`), only via explicit `:restore`; purge ≤ 24 h + 1 h, cascading to derived observations. Context delete ≤ 15 min. Team item delete ≤ 1 h. Erasure ≤ 24 h.
- Erasure: delete `u:`, all the person's `ta:` contexts, snapshots, conversations, sourced documents, exports; published proposals show "former member"; audit kept without content; no undo; backups age out per `backup.retention`.
- Publish a logical tombstone before acknowledging; block reads, derivatives and queued retains at once. Only the hub uses S3.

## 8.11 Export

- Export only items readable at export and delivery; revocation makes old handles, retries and ranges deliver zero bytes. Archive encrypted, deleted after seven days; hub handles only, never S3 URLs. Needs `data.export` (personal) or `memory.export` (bank).

## 8.12 Organisation knowledge layer

- Domains with owner and steward; one published page version; drafts never recalled.
- Sync removing more than 75 % of a domain is refused.

### Platform Knowledge Layer — K01–K07

- Hub contract, not a skill. Four scopes: private (`u:`/`ta:`), project (needs team and project membership), team, organisation. No implicit upward read; cross-scope publication needs a reviewed proposal and keeps all source restrictions.
- Page audience = (domain reader OR named agent) AND scope and delegated authority AND all §8.4 source conditions; carried in `acl_digest`.
- Schema changes need owner approval, typed diff and shadow migration; stale writers rejected.
- Connector envelope: idempotent replay, conflicting digests quarantined, stale epoch/watermark rejected by CAS. Removals above 75 % of the verified baseline refused until owner reconciliation.
- Publish: verify Git staging bytes, then one hub transaction CASes heads; Git supplies bytes only. Lint on change and nightly.

#### Knowledge v1 operation registry

- `POST /api/v1/knowledge/{operation}`; MCP `knowledge.<operation>`.
- Both: `list_domains`, `get`, `search`, `neighbors`, `impact`, `history`, `usage`, `create_draft`, `submit_feedback`. HTTP session only: `review`, `publish`, `restore`, `audit_only`.
- Discovery (OpenAPI, `tools/list`) filtered by grants, grants no object access; every call intersects principal, client, agent and delegation.
- Writes bind idempotency key, scope, payload digest, expected base version. Publish, restore, audit-only need a fresh human reviewer step-up; agent, PAT and delegated calls rejected.
- Traversal limits: 4 hops, 500 nodes, 2,000 authorized edges (2,000 examined), 1 MiB.

## 8.13 Screens

Screens 13 (memory), 14 (steward queue), 15 (knowledge).

## 8.14 Failure modes

- Service down: recall timeout 800 ms, turns continue (`memory.recall_skipped`); retain queued in Oban by `Idempotency-Key`, retried only on the original adapter after fresh authorization.
- Steward revoked mid-review: `steward_unassigned` on publish. Interrupted erasure resumes by idempotent step.

## 8.15 Acceptance

1–8. B03/B04 visibility, single write path, tags required, widening ⇒ `acl_widening_denied`, revoked source access exposes nothing anywhere.
9. Stale `expected_version` ⇒ `precondition_failed`, `rebase_needed`; racing approvals commit once.
10. Forget hides at once; undo creates one version; physical deletion checked.
11. Erasure leaves nothing searchable. 12. Export denies after revocation.
13. Sync removing > 75 % refused. 14. Service stopped: turns complete. 15. Protected-turn pilot gate ([ADR-0019 §9](../adr/0019-review-items-and-v1-guards.md#9-stateless-chat-pod-only-for-code-rejected)).

### Shared adapter contract tests

Run on Hindsight and every candidate adapter before enabling: round-trip, retry, isolation, project rights, no banks/`reflect`, interrupted calls, forged bank ⇒ zero provider calls, and [§13.12](13-operations-and-recovery.md#1312-acceptance). A test double cannot establish production isolation.

## 8.16 Decision records

ADR-0024, 0020, 0023, 0028, 0022, 0019, 0035.
