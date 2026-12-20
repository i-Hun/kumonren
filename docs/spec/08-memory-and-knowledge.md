# 8. Memory and knowledge

**Purpose.** This chapter specifies what agents remember and know: the memory banks (`u:`, `ta:`,
`t:`, `o:`, `o-pages`), the provenance record carried by every memory item, the ACL model, and how
ACLs pass to derived data. It also covers the single steward who alone moves knowledge into team
memory, the proposal lifecycle, conflicts and staleness, deletion, forgetting and export, and the
governed organisation knowledge layer. It closes review blockers **B03** (team-agent working state
leaking to other users) and **B04** (revocation not reaching copies and derived data). Everything
here is binding for the hub memory module, `kumoren-runtime` (memory provider), the Hindsight
extensions and the UI.

## 8.1 Building blocks and provenance

| Building block | Provenance | What we take / write |
|---|---|---|
| Hindsight memory service | adopt — https://github.com/vectorize-io/hindsight | banks, retain, recall, observations, document delete with cascade, tag filters; release tag and image digest pinned ([chapter 3](03-components.md)); nothing patched |
| Hindsight tenant and operation validator extensions | own, no reference | `TenantExtension` accepts only hub-signed requests; `OperationValidatorExtension` refuses any bank, tag filter or operation not in the signed claims. Built on Hindsight's public extension interfaces |
| Hermes Agent memory provider interface (`prefetch`, `sync_turn`, `on_session_end`, `on_pre_compress`, `on_memory_write`) | adopt+extend — https://github.com/NousResearch/hermes-agent | the hook interface unmodified; `kumoren-runtime` registers a provider that maps every hook to the hub Memory API |
| Hub Memory API, ACL filter, provenance store, proposals, steward flow, export, forget | own, no reference | hub module `Kumoren.Memory` |
| pgvector | adopt — https://github.com/pgvector/pgvector | vector search used by Hindsight and by the knowledge search |
| PostgreSQL row-level security | adopt — https://www.postgresql.org/docs/current/ddl-rowsecurity.html | hub memory tables (provenance, proposals, pages) are RLS-protected by owner and team |
| Git (governed pages history) | adopt — https://git-scm.com/docs | one repository of published knowledge pages; every publish is a commit |
| Unity Catalog ontology (domains, owned assets, governed metadata) | idea — https://github.com/unitycatalog/unitycatalog | the vocabulary of domains, owners and stewards for organisation knowledge; no code, no runtime dependency |

Hindsight runs in its own PostgreSQL database, separate from the `hub` and `oban` schemas
([chapter 3](03-components.md), [chapter 13](13-operations-and-recovery.md)). Agent pods never reach
Hindsight: every read and write goes through the hub. Store comparisons and rejected memory products
are in [references.md](../references.md) and [ADR-0020](../adr/0020-memory-layer.md); they are not
repeated here.

## 8.2 Levels, carriers and banks

Memory has three levels (personal, team, organisation) and two carriers. Hermes' own files in
`HERMES_HOME` (`MEMORY.md`, `USER.md`, `state.db`, `skills/`) travel in the `home` snapshot archive
([chapter 6](06-hermes-lifecycle.md)). Hindsight banks live behind the hub. The bank is the
long-term truth and the files are the working copy. Restoring a snapshot never rolls a bank back.

| Bank | Holds | Written by | Read by | Never |
|---|---|---|---|---|
| `u:<user>` | the person's facts, preferences, corrections, documents uploaded by the person | the person's personal agent (automatic retain); the person (correct, forget) | the person's personal agent; the person in the UI | read by any other user, by team agents, or by delegated targets |
| `ta:<agent>/<ctx>` | private working state of a team or service agent for one **caller context** (8.5) | that team agent, only inside that caller context | that team agent, only inside the same caller context; the caller in the UI | served to another user, to another caller context, or to members' agents |
| `t:<team>` | governed team facts, decisions and conventions, each a specific version | **the hub only**, as a result of a steward publish (8.6) | team members' agents and the team's agents, filtered by ACL tags | written by an agent or a connector |
| `o:<domain>` | learned organisation snippets from wikis, glossaries and repositories | connectors (8.12) | everyone, filtered per item by the source ACL tags | carry content whose source the reader cannot open |
| `o-pages` | governed organisation pages, `DRAFT → PUBLISHED` | the hub, on publish by a domain steward | everyone who sees the domain; drafts only by owners and stewards | change without a published version |

The banks of a turn are resolved by the hub from the turn token claim `mem`
([chapter 4](04-planes-and-contracts.md#48-gateway-api-and-turn-token)). The claim lists each bank
with its operations (`read`, `retain`, `propose`). A client never names a bank by id. When the
memory provider sends a bank name, the hub only checks it against the claim. An unknown or absent
bank is `not_found`, never a fallback to another bank.

`Authorizer` actions used by this chapter are `memory.read`, `memory.retain`, `memory.propose`,
`memory.approve`, `memory.forget`, `memory.export`, `memory.read_foreign` (break-glass: audited, the
bank owner notified), `knowledge.read`, `knowledge.draft` and `knowledge.publish`.

## 8.3 Provenance record

Every memory item carries one provenance record. Items include a Hindsight fact, observation or
document, a proposal, a team fact version, a knowledge snippet and a page version. The record is
kept in hub tables under RLS. Its id is stored as a tag on the Hindsight item, so the item and its
record cannot be separated.

| Field | Type | Meaning |
|---|---|---|
| `memory_id` | `mem_<uuidv7>` | id of the item in the hub |
| `bank` | string | bank of the item (`u:usr_…`, `ta:agt_…/ctx_…`, `t:team`, `o:domain`, `o-pages`) |
| `kind` | enum | `fact`, `observation`, `document`, `decision`, `convention`, `snippet`, `page_version`, `proposal` |
| `source_kind` | enum | `turn`, `tool_result`, `document_upload`, `connector`, `proposal`, `compression`, `correction` |
| `source_ref` | string | turn id and step, tool server and call id, document id and version, connector item URL, proposal id |
| `principal` | hash of (`iss`, `sub`) | the human on whose behalf the item was created |
| `agent_id`, `turn_id`, `chain_id` | ids | the agent, turn and delegation chain (if any) that produced the item |
| `acl_tags` | set of strings | the read condition of the item; the **intersection** of the ACLs of all inputs (8.4) |
| `acl_digest` | SHA-256 | digest of the canonical `acl_tags` set, used to group observations |
| `taint` | bool | the item derives from untrusted content (web page, external mail, tool output marked untrusted) |
| `derived_from` | list of `memory_id` | inputs of a derived item (observation, summary, proposal) |
| `confidence` | 0–1 | extraction confidence shown in the UI |
| `version`, `valid_until`, `superseded_by` | int, time, `memory_id` | versioning for `t:` and `o-pages`; staleness for every bank |
| `review_at` | time | review date for decisions and conventions (default 180 days) |
| `created_at`, `forgotten_at` | time | creation and tombstone time |

Provenance is append-only: a correction creates a new item whose `source_kind` is `correction` and
whose `derived_from` names the corrected item. A provenance record is deleted only by forget,
erasure or bank deletion (8.10), and the audit keeps an entry without content.

## 8.4 ACL model and derived data (closes B04)

### 8.4.1 ACL tags

An ACL tag is a condition the hub can evaluate on the current principal at read time. Tags are:
`user:<usr>`, `team:<team>`, `group:<idp-group>`, `src:<system>:<object>` (a source object whose ACL
lives in its own system, checked live via the connector), `ctx:<caller-context>` (8.5) and
`pii`. An item is readable by a principal only if the
principal satisfies **every** tag of the item. An empty tag set is never allowed. The hub rejects a
write without tags as `invalid_request`.

### 8.4.2 Derivation rule

Any item computed from other items or from turn content gets the **intersection** of the read
conditions of its inputs. Because tags are conjunctive, this means the **union** of their tag sets.
The rule is evaluated by the hub when the derived item is written, never by the agent. A derived
item cannot be readable by anyone who could not read all of its inputs.

| Derived data | Inputs | Who computes the tags | Where the tags live |
|---|---|---|---|
| Personal bank fact retained after a turn | the turn's user input, tool results and recalled items | hub, from the turn's **context tag set** (8.4.3) | provenance record and Hindsight tags |
| Hindsight observation or mental model | facts with the same `acl_digest` | hub isolates inputs by ACL and records `derived_from`; no autonomous consolidation | provenance record |
| Compressed history (Hermes context compression) | the dropped part of the session | `kumoren-runtime` reports the session's context tag set; retain via `on_pre_compress` gets those tags | provenance record; session tag sidecar in `HERMES_HOME` |
| Session state in `state.db` and `MEMORY.md`/`USER.md` | conversation content | `kumoren-runtime` writes the session tag sidecar `HERMES_HOME/kumoren/acl.json` (one entry per session and per memory file) | inside the `home` archive; its digest in the snapshot manifest |
| Restored `HERMES_HOME` | the snapshot generation | hub at restore (8.4.5) | manifest |
| Conversation record and its search index (hub) | turn events | hub, from the event's context tag set | hub table under RLS |
| Proposal | the proposed item and its sources | hub; shown to the steward as "source ACL" (8.6) | proposal record |
| Knowledge snippet in `o:` | one source document | connector, from the source ACL | provenance record |
| Export archive | everything exported | hub; each entry keeps its tags | archive manifest |

### 8.4.3 Context tag set and protected context

Every turn has a **context tag set**: the union of the tags of everything that entered the model
context in that turn. This covers recalled items, tool results (tagged by the MCP gateway from the
tool's resource selector, [chapter 9](09-registry-skills-mcp.md)), delegated call answers and files
read from team prefixes. `kumoren-runtime` keeps the set per session and step and reports it in the
`step.finished` event. The hub recomputes it from its own records and takes the union of the two
sets.

Context is **protected** when its tag set is narrower than the default audience of the carrier it
would be written to. For a personal agent, that means anything tagged beyond `user:<self>`, such as
team data, another team's rows in a delegated answer, or `src:` objects. Binding rules:

1. Protected context must never be written to an **unmanaged file**. Unmanaged files are files that
   carry no tag entry: `MEMORY.md`, `USER.md`, `skills/`, and files under `work`. `kumoren-runtime`
   disables the Hermes memory-write and skill-write tools for a session once its context becomes
   protected. A write attempted before that point is rolled back from the sidecar at turn end.
2. Protected context must never go to **automatic retain** into a bank whose readers are wider than
   the tag set. Automatic retain into `u:` is allowed only with the full context tag set attached,
   so the fact stays invisible to the person when the person loses a tag.
3. **If Hermes cannot keep protected and unprotected content apart**, the session switches to an
   **isolated no-persist session**. Hermes context compression, for example, produces one summary
   from mixed input. In such a session `on_pre_compress` and `sync_turn` retain nothing. The session
   is stored in `state.db` with its full tag set and the flag `no_persist`. `MEMORY.md` and
   `USER.md` are read-only. The session is dropped at restore when the principal no longer
   satisfies its tags (8.4.5). The UI shows "this conversation is not remembered" on such
   sessions.
4. Turns with `taint` set never retain automatically into any bank. A tainted item can reach `u:`
   only through an explicit user action ("remember this").

### 8.4.4 Checked at every reuse

ACL tags are evaluated **at every reuse**, never only at write time. Reuse includes every recall,
every UI read, every proposal display, every restore and every export. Losing a group, leaving a
team or losing access to a source object hides the affected items on the next reuse. Before
search results (including counts and snippets), recall, session reuse or any other read, the hub
resolves the full versioned lineage, checks current groups with the IdP and reauthorizes each
source against its authority. Session refresh, cached grants and backup-time ACLs never suffice.
Missing lineage, deletion, revocation, timeout or unavailable authority denies the item and all
descendants before disclosure. A restore cannot release data until this check succeeds.

### 8.4.5 Restore

At every wake the hub decides which sessions and memory files of the restored `home` archive the
principal may still see. The `restore` init container receives the snapshot manifest together with
a **drop list**: the session ids and memory file entries of the sidecar whose tags the principal no
longer satisfies. It removes them before Hermes starts. A dropped `MEMORY.md` or `USER.md` is
replaced by the last version whose tags are satisfied, or by an empty file. The drop is recorded as
an audit event with the session ids and no content. The manifest signature and digest checks of
[chapter 6](06-hermes-lifecycle.md) run before the drop list is applied.

### 8.4.6 What cannot be revoked

What a human has already read cannot be unread, and what a human copied elsewhere (a message
pasted into another chat, a downloaded file, a screenshot, a ticket) is outside Kumoren's control.
Revocation stops **future** reads and reuse by agents and in the UI. It does not erase knowledge
from people. The UI says so on the memory screen and in the erase dialog.

## 8.5 Team-agent private working state `ta:` (closes B03)

A team or service agent keeps working state between turns. Examples are intermediate notes, the
plan of a long task, and observations about a repository. Earlier designs let members' agents read
the team agent's bank, so the content one member brought into a conversation became readable by
other members. That design is replaced.

1. **Caller context.** A caller context `ctx` is derived by the hub as
   `ctx_<hash(agent_id, principal, scope)>`. The scope is one of: the conversation (web chat, or a
   Mattermost thread as seen by one linked human), the task run (task id and run id), or the
   delegated call (`chain_id` and the original caller,
   [chapter 7](07-team-agents-and-tasks.md)). The bank of that state is
   `ta:<agent>/<ctx>`, and every item in it carries the tag `ctx:<ctx>` in addition to the context
   tag set.
2. **Private per caller context.** The turn token claim `mem` of a team-agent turn contains exactly
   one `ta:` bank, the one of the current caller context. The `OperationValidatorExtension` refuses
   any other `ta:` bank and any tag filter without `ctx:<ctx>`. A different principal, or the same
   principal in another conversation, gets a different `ctx` and cannot read this state.
3. **Never served to another user.** `ta:` never appears in the `mem` claim of a personal agent, of
   a member's agent, or of a delegated target other than a fresh scope for that call. The UI shows
   a caller their own contexts under the team agent and shows nothing to other members. Platform
   admins see sizes and counts only. Reading the content is `memory.read_foreign` break-glass.
4. **The only path to shared memory** is a proposal (8.6). A team agent may create a proposal from
   its `ta:` state on behalf of the caller principal. The proposer field then names both the agent
   and the principal. The proposal shows the steward the source ACL, which includes `ctx:<ctx>`.
   Nothing from `ta:` reaches `t:` without a steward publishing a specific version.
5. **Lifetime.** A caller context expires 30 days after its last turn (setting
   `memory.taContextTtl`). Expiry deletes the bank through the Hindsight bank delete. When the
   principal leaves the team or is revoked, all contexts of that principal across the team's agents
   are deleted within one reconciliation cycle (at most 15 minutes after the hub learns of the
   change).
6. **Hermes sessions follow the same split.** A team agent keeps one Hermes session per caller
   context ([chapter 7](07-team-agents-and-tasks.md)). The session tag sidecar carries `ctx:<ctx>`,
   so a restored team-agent `HERMES_HOME` drops nothing it should keep and serves nothing across
   contexts.

## 8.6 Single steward and proposals

### 8.6.1 The steward

Each team has **exactly one steward** (owner decision 4: no second approver in v1). The team admin
assigns the steward with `PUT /api/v1/teams/{team_id}/steward` ([chapter 7](07-team-agents-and-tasks.md)).
The steward must be a member of the team's IdP group. If the steward leaves the group or is
revoked, the team has no steward until the team admin assigns a new one. Proposals keep waiting,
and their expiry clock keeps running. While no steward is assigned, publish returns
`steward_unassigned`. The steward also answers managed grant requests of tools owned by the team
([chapter 5](05-identity-and-security.md)). Those requests appear in the same queue (screen 14) but
follow the grant state machine of chapter 5, not this one.

A proposal made by the steward is decided by the team admin, because self-approval is forbidden
(`self_approval_forbidden`, [chapter 4](04-planes-and-contracts.md#49-error-catalogue)). The team
admin acts **instead of** the steward for that proposal, so it is still one approval. If the team
admin and the steward are the same person, the platform admin decides.

### 8.6.2 Proposal lifecycle

| State | Meaning | Next | Who |
|---|---|---|---|
| `submitted` | created by a member or by an agent on a principal's behalf; PII check and similarity search done | `in_review`, `withdrawn`, `expired` | proposer, hub |
| `in_review` | the steward opened it | `rebase_needed`, `published`, `rejected`, `withdrawn`, `expired` | steward, proposer |
| `rebase_needed` | the target item changed after the proposal was based on it (`base_version` < current) | `in_review` (after rebase), `rejected`, `expired` | hub (detects), proposer or steward (rebases) |
| `published` | the hub wrote version *n* into `t:` | terminal | hub, on steward publish |
| `rejected` | the steward rejected it with a reason (required, ≥ 10 characters) | terminal | steward |
| `withdrawn` | the proposer withdrew it | terminal | proposer |
| `expired` | 14 days without a decision (setting `memory.proposalTtl`) | terminal | hub (Oban job) |

Binding rules:

1. A proposal records `target` (`t:<team>` and the target item id, or "new"), `base_version`,
   `value` (the proposed text, ≤ 2,000 characters), `kind` (`fact`, `decision`, `convention`),
   `sources` (`memory_id` list), the source ACL (union of the source tags), `taint`, `pii_findings`
   and `similar_items` (the five most similar `t:` items, with ids and versions).
2. **Publish is version-bound.** `POST /api/v1/memory/proposals/{proposal_id}:approve` carries
   `expected_version` (the target's current version) and `proposal_version`. The hub writes version
   `expected_version + 1` of the target in one transaction with the proposal state change. If the
   target changed in the meantime, the hub writes nothing and returns `precondition_failed`, and
   the proposal moves to `rebase_needed`.
3. **Consent is limited to the proposer's own contribution.** Explicit submission releases the
   proposer's own `user:` and `ctx:` container restrictions on the submitted excerpt only, never
   those of an upstream input. Source records stay private. Require `acl_widening_confirmed: true`
   on publish. Refuse `pii`, another team's tags or any upstream condition not met by every
   target member at publish time (`acl_widening_denied`). No steward override of source rights.
4. **Publication preserves provenance.** Each `t:` version retains immutable input IDs, versions,
   `derived_from`, and all inherited conditions including `src:` and `group:`; add `team:<team>`
   and any narrowing tags. Apply 8.4.4 even if all members qualified at publication. Editing or
   paraphrasing never removes dependencies. A sanitized replacement requires a new proposal,
   independent permitted sources and steward review of the diff for protected content. Keep the
   rejected proposal ID as an audit link only. If independence is uncertain, retain the original
   lineage and restrictions or reject; a rewrite label is not evidence.
5. **Rejected, withdrawn and expired proposals are never recalled.** They are not in Hindsight at
   all. Proposals live in hub tables only, and only a published version is retained into `t:`.
6. Edits by the steward before publish create a new `proposal_version`. The diff shown is between
   the current target version and the proposal version being published.
7. Every transition is an audit event with the proposal id, versions, actor and reason.

### 8.6.3 Before/after visibility (B03 test)

The binding test of B03 is part of the acceptance (8.15). Member A's personal agent learns a fact,
and A proposes it. Before the steward decides, member B's agent recalls nothing of it from any
bank, and B's UI shows nothing. After a rejection, the same holds. After a publish of version *n*,
B's authorised agent recalls exactly the published value of version *n*, cites `t:<team>` version *n*, and
receives nothing from A's `u:` or from the proposal's sources. The same test is run with a team
agent: A's caller context in `ta:` stays invisible to B before and after the decision.

## 8.7 Recall, budget and ranking

The memory provider's `prefetch` calls `POST /v1/memory:recall`. The hub resolves the banks from
the turn token, queries them in parallel, filters every hit by ACL tags (8.4.4), merges, ranks and
cuts the result to the budget.

- **Budget is a cap, not an automatic allocation.** Recall never exceeds 1,600 tokens (personal
  600, team 600, organisation 400) on top of `MEMORY.md`/`USER.md`. Those are maxima for the banks
  the turn is allowed to query; a personal turn does not automatically inject the team bank or
  organisation pages every turn. Team recall is included only when the turn's task scope or agent
  profile includes it and its ACL passes. A relevance threshold applies, so "nothing relevant"
  costs 0 tokens. `reflect` is available only as an explicit tool.
- **Ranking:** governed (`t:`, `o-pages`) above learned (`u:`, `ta:`, `o:`); team above personal
  for team topics; then relevance; then recency.
- **Citations:** every hit returns `memory_id`, bank, version and a citation URI
  (`memory://t/<team>/<item>@<version>`, `knowledge://<domain>/<page>@<version>`). Hermes passes
  citations into the answer. The UI links them back to the item and version.
- **Latency:** merged recall p95 ≤ 300 ms. After 800 ms the turn continues without recall and the
  event `memory.recall_skipped` is emitted ([chapter 14](14-performance-and-quality.md)).
- **Taint:** recalled items with `taint` set mark the turn tainted ([chapter 5](05-identity-and-security.md)).

**Pilot measurement of protected turns.** The pilot records, for every personal turn, whether
protected context disables memory or skill writes, or forces `no_persist` (8.4.3). It reports the
numerator (impacted personal turns) and the denominator (all personal turns) over a nonzero
sample, not just a percentage. If the impacted fraction is ≥ 20 %, ADR-0019 §9 is revisited before
any expansion of the pilot. The protected-context policy is never weakened to lower the number.

## 8.8 Memory API

The runtime-facing endpoints use the turn token and the conventions of
[chapter 4](04-planes-and-contracts.md#44-conventions-shared-by-every-hub-contract). Mutations go
through the epoch check (`Kumoren-Hub-Epoch`, `Kumoren-Session-Epoch`). The memory API is also a
caller of `POST /internal/v1/mutations:authorize` for retain, propose and forget.

| Method and path | Auth | Request | Response | Errors |
|---|---|---|---|---|
| `POST /v1/memory:recall` | turn token | `query`, `step_seq`, optional `banks` (subset of the claim) | `hits` (text, `memory_id`, bank, version, citation, tags digest), `tokens_used` | `token_expired`, `forbidden`, `memory_unavailable` |
| `POST /v1/memory:retain` | turn token, `Idempotency-Key: <turn_id>:<step_seq>` | `items` (text, kind, `source_ref`), `context_tags` | `memory_ids` | `stale_epoch`, `forbidden`, `invalid_request`, `memory_unavailable` |
| `POST /v1/memory/proposals` | turn token, `Idempotency-Key` | `target`, `base_version`, `value`, `kind`, `sources` | `proposal_id`, state | `forbidden`, `stale_epoch` |
| `POST /v1/memory/files:mirror` | turn token | `file` (`MEMORY.md`, `USER.md`), digest, `context_tags` | `200` | `forbidden` (protected context, 8.4.3) |
| `GET /api/v1/memory/facts?bank=&q=&after=` | session | — | facts with provenance | `forbidden`, `memory_unavailable` |
| `PUT /api/v1/memory/facts/{memory_id}` | session, `Idempotency-Key` | corrected `value`, `expected_version` | new `memory_id` (correction) | `precondition_failed`, `forbidden` |
| `POST /api/v1/memory/facts/{memory_id}:forget` | session, `Idempotency-Key` | — | tombstone, `undo_until` | `forbidden`, `memory_unavailable` |
| `POST /api/v1/memory/facts/{memory_id}:restore` | session | — | restored fact | `not_found` (undo window over) |
| `POST /api/v1/memory/proposals` | session, `Idempotency-Key` | as above, from the UI | `proposal_id` | `forbidden` |
| `GET /api/v1/memory/proposals?team_id=&state=&after=` | session | — | queue (steward) or own proposals (member) | `forbidden` |
| `GET /api/v1/memory/proposals/{proposal_id}` | session | — | proposal, diff, source ACL vs target ACL, similar items | `forbidden`, `not_found` |
| `POST /api/v1/memory/proposals/{proposal_id}:rebase` | session | `base_version` | new `proposal_version` | `precondition_failed` |
| `POST /api/v1/memory/proposals/{proposal_id}:approve` | session (steward), `Idempotency-Key` | `expected_version`, `proposal_version`, `acl_widening_confirmed`, optional narrowing tags | published item and version | `forbidden`, `self_approval_forbidden`, `precondition_failed`, `acl_widening_denied`, `steward_unassigned` |
| `POST /api/v1/memory/proposals/{proposal_id}:reject` | session (steward) | `reason` | state | `forbidden`, `invalid_request` |
| `POST /api/v1/memory/proposals/{proposal_id}:withdraw` | session (proposer) | — | state | `forbidden` |
| `GET /api/v1/memory/contexts?agent_id=` | session | — | the caller's own `ta:` contexts (sizes, last use) | `forbidden` |
| `DELETE /api/v1/memory/contexts/{ctx_id}` | session | — | `202` | `forbidden` |
| `POST /api/v1/me/export` | session | `include` (list) | `export_id` | `forbidden` |
| `DELETE /api/v1/me/data` | session, re-authentication | `confirm` | erase job id | `forbidden` |

Three codes are new in this chapter and must be added to the
[error catalogue of chapter 4](04-planes-and-contracts.md#49-error-catalogue) by the integrator.
Recall never fails a turn with `memory_unavailable`: the provider skips recall and the turn
continues.

| Code | HTTP | Meaning | `retry` |
|---|---:|---|---|
| `memory_unavailable` | 503 | the memory service or Hindsight cannot answer | `after` |
| `acl_widening_denied` | 403 | publishing would expose content whose source ACL the team does not satisfy | `never` |
| `steward_unassigned` | 409 | the team has no steward; nothing can be published | `never` |


## 8.9 Conflicts, staleness and supersession

- **Personal (`u:`).** The hub may invoke Hindsight on one isolated, freshly
  authorized source set only. Disable background consolidation: a validator callback is not a
  security boundary. Skip the run if isolation or full lineage is unavailable. Retain, reflect
  and consolidation inference require an explicit approved model and a chapter 10 reservation
  charged to the owning principal; no budget or route means no inference. A correction from the person invalidates the
  old item (`valid_until` = now) and retains the new one with `source_kind: correction`. An
  agent-detected contradiction is shown as two facts with a "conflict" marker until the person
  corrects one.
- **Team (`t:`) and organisation pages.** A proposal that contradicts an item is shown next to that
  item: the similarity search lists it under `similar_items`, and the steward sees both. Only a
  steward action supersedes an item, by setting `valid_until` and `superseded_by` on the old version
  as part of the publish. An older version stays in the audit and in the page history. Recall never
  returns a superseded version.
- **Stale base.** A proposal based on an old version becomes `rebase_needed` (8.6.2). Publishing it
  unchanged would restore stale guidance, so it cannot be published until rebased.
- **TTL.** Gotchas and incidents expire after 30 days unless pinned. Decisions and conventions have
  a `review_at` (180 days). On that date the item appears in the steward queue as "review due" and
  is still recalled, ranked below items that are not due. It moves to `expired` after a further 30
  days without a decision.
- **Concurrency.** Every write to `t:` and `o-pages` is version-checked (`expected_version`). Two
  stewards cannot conflict because there is one per team. A steward and a team admin acting on a
  steward's own proposal are serialized by the version check.

## 8.10 Forget, deletion and erasure

| Action | Who | Scope | Effect | Time |
|---|---|---|---|---|
| Forget a fact | the person (own `u:`); the caller (own `ta:` context) | one item | tombstone; hidden from recall and search immediately; undo within 24 h (`memory.forgetUndoWindow`); then Hindsight document/memory delete, which cascades to observations derived from it; provenance record deleted | immediate hide, purge ≤ 24 h + 1 h |
| Delete a caller context | the caller; hub on expiry or departure | one `ta:` bank | Hindsight bank delete; sidecar sessions with that `ctx:` tag dropped at the agent's next restore | ≤ 15 min |
| Retire a team item | steward | one `t:` item | `valid_until` = now; not recalled; kept in history | immediate |
| Delete a team item | steward with team admin | one `t:` item, all versions | Hindsight delete by item tag; git history keeps the page text unless purged by a platform admin | ≤ 1 h |
| Leave a team | IdP (group removed) | all team scopes | team banks removed from the next turn token; the person's `ta:` contexts in the team deleted; items tagged `team:<t>` hidden from the person's own `u:` recall (not deleted: the person's own facts derived from team data are kept, but invisible while the tag is unsatisfied) | next heartbeat (≤ 30 s) for running turns; ≤ 15 min for deletion |
| Erase personal data (right to be forgotten) | the person; platform admin on request | person | personal bank `u:` deleted; all the person's `ta:` contexts deleted; snapshot chain of the personal agent purged; conversation record and its index deleted; documents whose provenance names the person as source deleted; proposals by the person anonymised (proposer replaced by "former member") if published, deleted if not; export archives deleted; audit entries kept without content | ≤ 24 h; backups age out per `backup.retention` |

Binding rules:

1. Forget has no undo window during erasure. Erasure is final.
2. Published team items proposed by an erased person stay under the steward's control. The steward
   may delete them; by default they stay anonymised ([chapter 2](02-roles-and-journeys.md)).
3. Backups are not edited. A restored backup replays the deletion log before serving traffic
   ([chapter 13](13-operations-and-recovery.md), B09). The deletion log is kept for at least
   `backup.retention` and holds ids only.
4. The UI states on the forget and erase dialogs that forgetting does not remove what people have
   already read or copied (8.4.6).

## 8.11 Export

`POST /api/v1/me/export` produces one archive (JSON plus files) with conversations, snapshots,
files, `u:` facts with provenance, the person's own `ta:` contexts, proposals made by the person,
artifacts and skill pins ([chapter 2](02-roles-and-journeys.md)). Rules:

- The archive contains only items the person can read **at export time**. Items whose tags the
  person no longer satisfies are listed by id and reason ("source access lost"), without content.
- Team (`t:`) and organisation content is not exported as a person's data. Citations in exported
  conversations keep their URIs.
- Encrypt the archive at rest and delete it after seven days. Its manifest binds every entry to
  immutable source IDs, versions and `acl_tags`. Issue a ten-minute **hub handle**, not an S3 URL.
- **Protected reads** (also workspace bundles, restores, job inputs, outputs and logs): bind the
  handle to the caller, purpose and object version. Before every GET, retry or range request the hub
  authenticates the reader, checks current object rights and rechecks every contributing source
  under 8.4. Reject a missing manifest, revoked right or unreachable source before sending any
  bytes of the bundle. Stream through the authenticated API with `Cache-Control: no-store`, never
  redirect to storage. Workers use their scoped identity and the original principal, not a broader
  service grant; a job presents `job:<job_id>` bound to that job, principal, purpose and object
  version. Only proven source-independent internal transfers may use direct presigned GETs.
- Export is `memory.export`. Exporting another person's data is `memory.read_foreign` break-glass.

## 8.12 Organisation knowledge layer

The organisation level follows the **Unity Catalog ontology idea**: knowledge is organised in
**domains**. Each domain has an owner, a domain steward and **governed assets** (pages) with
explicit lifecycle and lineage. Kumoren takes only the vocabulary and the governance model. It
runs no catalog service and imports no code.

- **Learned snippets (`o:<domain>`).** Connectors (wiki, git repository, glossary) sync source
  documents into snippets, each tagged with the source ACL (`src:<system>:<object>` and the groups
  the source allows). A source document stays in its system; snippets link back. A sync that would
  remove more than 75 % of a domain's snippets is refused and alerts the domain owner (fail-safe
  against a broken connector).
- **Governed pages (`o-pages`).** A page has owners, a steward, a visibility (domain readers, plus
  optionally named agents), snippets with citations and a version history. Page states are
  `draft`, `in_review`, `published`, `superseded`, `audit_only` and `archived`. Only one version of
  a page is `published`. A publish creates a new version, commits the page text to the git
  repository, retains the snippets into `o-pages` and supersedes the previous version. A version
  can be kept as `audit_only`: readable in history, never recalled.
- **Drafts.** `knowledge.create_draft` is available to agents as a tool, and the UI offers "Propose
  change". Drafts are visible to owners and stewards only and are never recalled.
- **Citations.** A citation URI names a page or snippet **and a version**. If a cited version is
  deleted, the citation renders as "unresolved". The page shows an error with the URI, and the
  steward repoints or restores the version.
- **Team knowledge snippets.** A snippet proposed from team work to a domain enters the domain
  steward's queue as a proposal with `target = o-pages`. The same rules as 8.6 apply, with the
  domain steward in the steward role.

## 8.13 Screens

![Personal memory](mockups/13-memory.png)

**Screen 13 — Personal memory.** *Role:* a member, on their own bank `u:<user>` only. *Shows:* the
facts the agent remembers, with fact text, source (turn number, document and version, or an
operation key), creation time, confidence and per-row actions. Also shown: a "Proposals to team"
panel (pending with the steward named, published this quarter, rejected with reasons, and each
proposal's state such as "rebase needed" or "in review"); a "What the agent may read" panel (the
personal bank read/write, the team bank `t:` read, published knowledge pages only, other users
none); and the notice that forgetting does not unread text people have already read. *Actions:*
correct a fact, forget a fact (undo for 24 h), propose a fact to the team, search facts, open the
steward queue (link, steward only). *API calls:* `GET /api/v1/memory/facts?bank=u:{user}&q=&after=`,
`PUT /api/v1/memory/facts/{memory_id}` (correct, `expected_version`),
`POST /api/v1/memory/facts/{memory_id}:forget`, `POST /api/v1/memory/facts/{memory_id}:restore`,
`POST /api/v1/memory/proposals`, `GET /api/v1/memory/proposals?state=&after=` (own proposals).
*States:* **loading** — "reading N facts from bank u:…" with skeleton rows; **empty** — "no facts
yet — memory fills as you work with your agent"; **error/denied** — opening a team item tagged for
a narrower group returns `403 forbidden` without content. On `memory_unavailable`, hide cached
results and disable forget and correct until reconnect;
**recovery** — an accidentally forgotten fact is restored within the undo window with source and
confidence kept, and the audit event id is shown.

![Steward queue](mockups/14-steward.png)

**Screen 14 — Steward queue.** *Role:* the team's single steward (write); the team admin for
proposals made by the steward (8.6.1); other members get `403` and may only propose. *Shows:* the
queue of proposals (facts, knowledge snippets) and managed grant requests of team tools, ordered by
staleness and then by age; for the selected proposal: id, proposer and source bank, target
(`t:<team>` and the version to be written), the proposed value, a version diff against the current
target, the sources, a **source ACL vs target ACL** table (who can read, which agents) and the
warning that source permissions still apply after publication, and a reject
reason field. *Actions:* rebase onto the current version, edit the value, publish version *n*,
reject with reason, open a managed grant request ([chapter 5](05-identity-and-security.md)).
*API calls:* `GET /api/v1/memory/proposals?team_id=&state=&after=`,
`GET /api/v1/memory/proposals/{proposal_id}`, `POST /api/v1/memory/proposals/{proposal_id}:rebase`,
`POST /api/v1/memory/proposals/{proposal_id}:approve` (`expected_version`, `proposal_version`,
`acl_widening_confirmed`), `POST /api/v1/memory/proposals/{proposal_id}:reject`. *States:*
**loading** — "rebasing proposal against current version…" while a rebase runs; **empty** — "no
proposals waiting — the queue is clear"; **error/denied** — a non-steward sees `403 forbidden`,
"only the team steward can publish; you may propose"; a publish racing a change of the target
returns `precondition_failed`, the screen says "version conflict — nothing was written" and moves
the proposal to `rebase_needed`; `acl_widening_denied` names the blocking tag and offers "propose an
independently sourced replacement"; **recovery** — after a rebase the proposal returns to `in_review` with "publish
retry is ready", and a retried publish with the same `Idempotency-Key` writes once.

![Knowledge page](mockups/15-knowledge.png)

**Screen 15 — Knowledge page.** *Role:* everyone who sees the domain reads published versions;
owners and the steward see drafts and publish; a member may propose a change. *Shows:* page title,
status and version, owners, steward, visibility (members and named agents), last update, snippets
each with citations to source pages or tool results (with versions), the version history (current,
audit only, superseded, draft) and "used by" (agents that cite the page, with their state, for
example a suspended service agent). *Actions:* read, follow a citation, propose a change (creates a
draft), publish a draft (steward), mark a version `audit_only`, restore an earlier version
(steward). *API calls:* `GET /api/v1/knowledge/pages/{page_id}?version=`,
`GET /api/v1/knowledge/pages/{page_id}/versions`, `POST /api/v1/knowledge/pages/{page_id}/drafts`,
`POST /api/v1/knowledge/pages/{page_id}:publish` (`expected_version`),
`POST /api/v1/knowledge/pages/{page_id}/versions/{version}:restore`,
`GET /api/v1/knowledge/pages/{page_id}/usage`. *States:* **loading** — "rendering page and
citation index"; **empty** — "no snippets — this page is a draft with no published content";
**error/denied** — a reader outside the visibility gets `403 forbidden` with "ask the owner for a
share", and a snippet whose source the reader cannot see is omitted rather than shown greyed;
a citation whose version was deleted is shown as unresolved with its URI; **recovery** — the
steward restores an earlier version after an accidental publish, the restored text becomes a new
version, and citations are repointed.

## 8.14 Failure modes

| Failure | Detection | Behaviour |
|---|---|---|
| Hindsight down or slow | recall timeout 800 ms; health check | turns continue without recall (`memory.recall_skipped`); retain is queued in an Oban job keyed by `Idempotency-Key` and retried; UI shows `memory_unavailable` and disables forget |
| Validator extension missing or older than the hub expects | hub startup check of the extension version | the hub refuses to send memory requests; postflight fails ([chapter 12](12-installation.md)) |
| Request to Hindsight not signed by the hub | `TenantExtension` | refused and logged; alert |
| Connector or IdP unavailable | live check on every read | hide affected items and derivatives, including cached results |
| Group change during a turn | heartbeat re-evaluation ([chapter 4](04-planes-and-contracts.md#452-rules)) | new turn token without the bank; the next recall excludes the items |
| Hermes writes `MEMORY.md` from protected context | sidecar check at turn end | the write is reverted in the `home` archive before commit, and an audit event is emitted |
| Steward revoked mid-review | IdP check | queue becomes unowned; `steward_unassigned` on publish; team admin notified |
| Publish transaction fails after Hindsight retain | hub transaction rollback; reconciler compares `t:` items to published versions | orphan Hindsight item deleted by tag; publish retried by the steward with the same key |
| Erasure interrupted | erase job state | job resumes by step; each step is idempotent |
| Backup restore | restore drill | deletion log replayed before traffic ([chapter 13](13-operations-and-recovery.md)) |

## 8.15 Acceptance

1. **B03, personal path.** Member A proposes a fact. Before the decision, member B's agent recall
   and B's UI return nothing of it. After rejection, the same holds. After publish of version *n*,
   B's authorised agent recalls exactly the value of version *n* with citation `t:<team>@n`, and nothing from
   A's `u:` bank.
2. **B03, team agent.** A and B talk to the same team agent in separate conversations. B's turns
   cannot read any item of A's caller context (validator refusal logged, recall empty). A request
   forged with A's `ta:` bank in B's turn is refused by the `OperationValidatorExtension`.
3. **B03, single path.** No API, connector or agent tool writes into `t:` except the steward
   publish. Verified by attempting a retain into `t:` with each credential type and getting
   `forbidden`.
4. **B04, compression.** A personal agent reads a team document; the turn is compressed; the person
   is removed from the team's group. At the next turn, recall from `u:` returns no fact derived
   from that document, and the compressed summary is not in the model context.
5. **B04, restore.** Same setup, but the agent sleeps and wakes after the group change. The restored
   `HERMES_HOME` no longer contains the protected sessions (drop list applied), `MEMORY.md` holds no
   protected content, and the audit shows the drop event.
6. **B04, isolated session.** A session that mixes protected and unprotected content and is
   compressed is marked `no_persist`, and nothing from it reaches any bank.
7. Every item in every bank has a provenance record with a non-empty `acl_tags`; a write without
   tags is refused with `invalid_request`.
8. Publishing a proposal whose source ACL includes another team's tag is refused with
   `acl_widening_denied`; only an independently sourced replacement can omit that restriction.
   Publish unchanged while all qualify, then remove B from the source group but not the team.
   Search, recall, history, export and restore from a pre-removal backup expose nothing to B.
   Repeat with the source down and a warm cache. An eligible reader succeeds after recovery.
   Issue two handles before revocation. Read one successfully; revoke, then try the unused handle,
   retry the first and request a range before expiry. Expect zero bytes for all three, also on
   source outage and for workspace and job downloads. A different reader cannot reuse either link.
9. Publish with a stale `expected_version` writes nothing and returns `precondition_failed`; the
   proposal shows `rebase_needed`.
10. Forget hides a fact immediately, restore within 24 hours brings it back with provenance, and
    after the window the item and derived observations are gone from Hindsight.
11. Erasure leaves no searchable fact, file or conversation of the person; published proposals show
    "former member".
12. Export contains only items readable at export time; lost-access items appear as ids with a
    reason.
13. A connector sync that would remove more than 75 % of a domain's snippets is refused.
14. With Hindsight stopped, chat turns still complete, and recall is reported as skipped.
15. The pilot report gives impacted personal turns and total personal turns over a nonzero sample,
    with both numbers. A fraction ≥ 20 % opens the ADR-0019 §9 review before expansion; the
    protected-context policy is unchanged.

## 8.16 Decision records

- [ADR-0024: Private team-agent state, single steward, derived-data ACL](../adr/0024-private-team-agent-state-single-steward.md) — created by this chapter, closes B03 and B04.
- [ADR-0020: Memory layer](../adr/0020-memory-layer.md) — levels, carriers, Hindsight, Unity ontology verdict; the `ta:` read rule of its bank table is superseded by ADR-0024.
- [ADR-0023: Synchronous delegation v1](../adr/0023-synchronous-delegation-v1.md) — memory dimension of the rights intersection.
- [ADR-0028: Workspace snapshots: two archives](../adr/0028-workspace-snapshots-two-archives.md) — `home` archive carrying the session tag sidecar.
- [ADR-0022: Background start check and revocation](../adr/0022-background-start-check-and-revocation.md) — group re-reads that trigger ACL changes.
- [ADR-0019: Review items and v1 guards](../adr/0019-review-items-and-v1-guards.md) — pod-per-agent premise measured by 8.7.
- [ADR-0035: Provenance modes for every component](../adr/0035-provenance-modes.md) — labels of 8.1.
