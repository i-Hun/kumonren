# 8. Memory and knowledge

**Purpose.** This chapter specifies what agents remember and know: logical scopes (`u:`, `ta:`,
`t:`, `o:`, `o-pages`), the provenance record carried by every memory item, the ACL model, and how
ACLs pass to derived data. It also covers the single reviewer who moves knowledge into team
memory, the proposal lifecycle, conflicts and staleness, deletion, forgetting and export, and the
governed organisation knowledge layer. It closes review blockers **B03** (team-agent working state
leaking to other users) and **B04** (revocation not reaching copies and derived data). Everything
here is binding for the hub memory module, the Engine (Memory API client), all memory adapters,
the Hindsight extensions and the UI.

## 8.1 Building blocks and provenance

| Building block | Provenance | What we take / write |
|---|---|---|
| Hindsight memory service | adopt — https://github.com/vectorize-io/hindsight | banks, retain, recall, observations, document delete with cascade, tag filters; release tag and image digest pinned ([chapter 3](03-components.md)); nothing patched |
| Hindsight tenant and operation validator extensions | own, no reference | Require hub-authenticated tenancy. Treat `OperationValidatorExtension` as defense in depth only; the hub adapter enforces scope even on paths without a callback. |
| Native Engine memory operations | own; [Hermes](https://github.com/NousResearch/hermes-agent) is a historical reference only | typed recall and retain call the hub Memory API; session transitions stay separate; no extension callbacks |
| Typed Gleam `MemoryPort`, adapters, hub Memory API, ACL filter, provenance store, proposals, steward flow, export, forget | own, no reference | hub module `kumoren/memory` |
| pgvector | adopt — https://github.com/pgvector/pgvector | vector search inside Hindsight, including indexed knowledge |
| PostgreSQL row-level security | adopt — https://www.postgresql.org/docs/current/ddl-rowsecurity.html | hub memory tables (provenance, proposals, pages) are RLS-protected by owner and team |
| Git (governed pages history) | adopt — https://git-scm.com/docs | one repository of published knowledge pages; every publish is a commit |
| Unity Catalog ontology (domains, owned assets, governed metadata) | idea — https://github.com/unitycatalog/unitycatalog | the vocabulary of domains, owners and stewards for organisation knowledge; no code, no runtime dependency |

Hindsight runs in its own PostgreSQL database in the same cluster as the `hub` and `oban` schemas
([chapter 3](03-components.md), [chapter 13](13-operations-and-recovery.md)). Agent pods never reach
any memory service: every read and write goes through the hub. Store comparisons and rejected memory products
are in [references.md](../references.md) and [ADR-0020](../adr/0020-memory-layer.md); they are not
repeated here.

### 8.1.1 Typed Gleam port (KUM-MEMORY-PORT)

The hub calls one configured `MemoryPort`. The first built-in adapter uses the Hindsight API,
not its database. Another service needs an implementation of the same contract, the shared tests
in §8.15 and configuration selecting that adapter, with no core or Engine edits. Kumoren does not
implement its own memory engine, vector index or fallback store.

| Required operation | Typed input and result |
|---|---|
| Recall, get, list, export | Authorized scope and selector (query and limit, item version or cursor) → bounded hits or entries with content, scope, hub ID, version and provenance reference |
| Retain, correct, invalidate | Scoped item, provenance reference, ACL conditions, idempotency key and version precondition where applicable → acknowledged ID and version |
| Delete | Authorized item, document or scope and idempotency key → deletion status covering derived content and embeddings (§8.10) |

Each request binds the acting identity, caller context, allowed operation and scope. Adapters
translate provider responses into Gleam result types, distinguishing denial, missing items,
version conflicts and unavailability. Provider IDs and wire formats stay inside the adapter.
Native banks and `reflect` are **optional capabilities**. Without banks, enforce equivalent
scope isolation and deletion using provider controls or reject the adapter. Without `reflect`,
omit the tool. Never emulate either capability with a second engine.

Selecting another adapter does not migrate, delete or expose existing data. Migration is a
separate operator action: verify IDs, versions, lineage, ACLs and deletion records before
serving imported items. Keep outstanding erasure obligations bound to the original store.

Before calling the provider, derive the bank and mandatory filters from the authenticated
principal and context. Reject client-selected tenants, broader filters and missing claims even
when the provider would accept them. Require an authenticated hub-only path, not default
provider tenancy. Map every hit back to the authoritative hub version and full lineage before
ranking, counting or disclosure. Disable provider paths that cannot constrain inputs, including
unscoped background extraction, retries and consolidation. A configured extension is not proof
that a given request or worker invokes it ([upstream boundaries](upstream-boundaries.md)).

## 8.2 Levels, carriers and banks

Memory has three levels (personal, team, organisation) and two carriers. Versioned session records,
`MEMORY.md`, `USER.md` and skill data under `KUMOREN_HOME` travel in the `home` snapshot archive
([chapter 6](06-hermes-lifecycle.md)). Only eligible entries travel. Working notes and long-term
memory have separate lifecycles. A workspace wake never rolls back long-term memory. Disaster
recovery restores the common cut under §13.6.3 and reapplies current denies. Session history,
task state and checkpoints belong to the session and task systems, not the memory service;
recall neither reconstructs nor advances them.

“Bank” in the hub API, token, UI and tables below means a logical scope, whether or not the
provider has native banks. Project memory is a restricted subset of team memory, not a new level.

`KUMOREN_HOME=/home/agent/.kumoren`. `state.db` is a disposable local SQLite cache, excluded
from snapshots and never consulted for authority. Rebuild it only from authorized records.
`config.yaml` is a trusted read-only mount. Skills are data, never executable code.

| Bank | Holds | Written by | Read by | Never |
|---|---|---|---|---|
| `u:<user>` | the person's facts, preferences, corrections, documents uploaded by the person | the person's personal agent (automatic retain); the person (correct, forget) | the person's personal agent; the person in the UI | read by any other user, by team agents, or by delegated targets |
| `ta:<agent>/<ctx>` | private working state of a team or service agent for one **caller context** (8.5) | that team agent, only inside that caller context | that team agent, only inside the same caller context; the caller in the UI | served to another user, to another caller context, or to members' agents |
| `t:<team>` | governed team facts, decisions and conventions, each a specific version | **the hub only**, as a result of a reviewer decision (8.6) | team members' agents and the team's agents, filtered by ACL tags | written by an agent or a connector |
| `o:<domain>` | learned organisation snippets from wikis, glossaries and repositories | connectors (8.12) | everyone, filtered per item by the source ACL tags | carry content whose source the reader cannot open |
| `o-pages` | governed organisation pages, §8.12 lifecycle | the hub, on publish by a domain steward | authorized domain readers subject to source restrictions; drafts only by owners and stewards | change without a published version |

**Project access.** Bind each project item and proposal to `t:<team>` and `project:<id>`.
Require current team and project access for reads, proposals and review, including for agents
acting on a member's behalf. Only the hub writes after the §8.6.1 reviewer approves that version.
Check §8.6 against the project's authorized audience; never drop the project condition on
publication or derivation. Team membership alone grants no project access.

The banks of a turn are resolved by the hub from the turn token claim `mem`
([chapter 4](04-planes-and-contracts.md#48-gateway-api-and-turn-token)). The claim lists each bank
with its operations (`read`, `retain`, `propose`). The Engine may select only a scope within
that claim, never supply an arbitrary bank ID. An unknown or absent
bank is `not_found`, never a fallback to another bank.

`Authorizer` actions used by this chapter are `memory.read`, `memory.retain`, `memory.propose`,
`memory.approve`, `memory.forget`, `memory.export`, `memory.read_foreign` (break-glass: audited, the
bank owner notified), `knowledge.read`, `knowledge.draft` and `knowledge.publish`.

## 8.3 Provenance record

Every memory item carries one provenance record. Items include a fact, observation or
document, a proposal, a team fact version, a knowledge snippet and a page version. The record is
kept in hub tables under RLS. The adapter binds the hub ID and version to each stored
item (Hindsight uses tags). Reject a missing or mismatched binding; provider metadata is not
proof of authority.

| Field | Type | Meaning |
|---|---|---|
| `memory_id` | `mem_<uuidv7>` | id of the item in the hub |
| `bank` | string | bank of the item (`u:usr_…`, `ta:agt_…/ctx_…`, `t:team`, `o:domain`, `o-pages`) |
| `kind` | enum | `fact`, `observation`, `document`, `decision`, `convention`, `snippet`, `page_version`, `proposal` |
| `source_kind` | enum | `turn`, `tool_result`, `document_upload`, `connector`, `proposal`, `compression`, `correction` |
| `source_ref` | string | turn id and step, tool server and call id, document id and version, connector item URL, proposal id |
| `principal` | hash of (`iss`, `sub`) | the human on whose behalf the item was created |
| `agent_id`, `turn_id`, `chain_id`, `call_id` | ids | the agent, turn and delegation chain (if any) that produced the item |
| `acl_tags` | set of strings | the read condition of the item; the **intersection** of the ACLs of all inputs (8.4) |
| `acl_digest` | SHA-256 | digest of the canonical `acl_tags` including policy references, used to group observations |
| `taint` | bool | the item derives from untrusted content (web page, external mail, tool output marked untrusted) |
| `derived_from` | list of (`memory_id`, version) | inputs of a derived item (observation, summary, proposal) |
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
`user:<usr>`, `team:<team>`, `project:<id>`, `group:<idp-group>`, `src:<system>:<object>` (a source object whose ACL
lives in its own system, checked live via the connector), `ctx:<caller-context>` (8.5) and
`pii` and `audience:<policy-version>` (§8.12). An item is readable by a principal only if the
principal satisfies **every** tag of the item. An empty tag set is never allowed. The hub rejects a
write without tags as `invalid_request`. `ctx:` requires the exact §8.5 context (or its authenticated
caller inspecting that context); ordinary personal chats add `user:`, not `ctx:`. `pii` requires
the verified data subject and a permitted private purpose; unknown subject denies. `taint` is
provenance, not an ACL tag. Bank readership is necessary, never sufficient.

### 8.4.2 Derivation rule

Any item computed from other items or from turn content gets the **intersection** of the read
conditions of its inputs. Because tags are conjunctive, this means the **union** of their tag sets.
The rule is evaluated by the hub when the derived item is written, never by the agent. A derived
item cannot be readable by anyone who could not read all of its inputs. The only release is the consented
excerpt of §8.6.2: derive from that separately authorized contribution, not the private container.

| Derived data | Inputs | Who computes the tags | Where the tags live |
|---|---|---|---|
| Personal bank fact retained after a turn | the turn's user input, tool results and recalled items | hub, from the turn's **context tag set** (8.4.3) | provenance record and adapter metadata |
| Provider observation or mental model | facts with the same `acl_digest` | hub isolates inputs by ACL and records `derived_from`; no autonomous consolidation | provenance record |
| Compressed history | every contributing session item | Engine reports the full tag union; hub verifies against source and step records | provenance record and session index |
| Versioned sessions and memory files | conversation content | Engine supplies `KUMOREN_HOME/kumoren/acl.json`; hub checks coverage and adds its own lineage | per-entry index, digest in signed manifest |
| Restored `KUMOREN_HOME` | the snapshot generation | hub at restore (8.4.5) | manifest |
| Conversation record and its search index (hub) | turn events | hub, from the event's context tag set | hub table under RLS |
| Proposal | the proposed item and its sources | hub; shown to the steward as "source ACL" (8.6) | proposal record |
| Knowledge snippet in `o:` | one source document | connector, from the source ACL | provenance record |
| Export archive | everything exported | hub; each entry keeps its tags | archive manifest |

### 8.4.3 Context tag set and protected context

Every turn has a **context tag set**: the union of the tags of everything that entered the model
context in that turn. This covers recalled items, tool results (tagged by the MCP gateway from the
tool's resource selector, [chapter 9](09-registry-skills-mcp.md)), delegated call answers and files
read from team prefixes. The Engine keeps the set per session and step and reports it in the
`step.finished` event. The hub recomputes it from its own records and takes the union of the two
sets. Never pick the larger set. Unresolved inputs block use and persistence.

Context is **protected** when its tag set is narrower than the default audience of the carrier it
would be written to. For a personal agent, that means anything tagged beyond `user:<self>`, such as
team data, another team's rows in a delegated answer, or `src:` objects. Binding rules:

1. Protected context must never be written to an **unmanaged file**. The Engine blocks writes
   to `MEMORY.md`, `USER.md`, skills and `/work` (including terminal commands) from protected
   context. File-level provenance supports exclusion, not fine-grained sharing. Stage changes
   separately; discard unsafe changes before commit and audit the rejection.
2. Protected context must never go to **automatic retain** into a bank whose readers are wider than
   the tag set. Automatic retain into `u:` is allowed only with the full context tag set attached,
   so the fact stays invisible to the person when the person loses a tag.
3. **Mixed content that cannot be separated** forces an isolated `no_persist` session. A single
   summary of mixed input is one example. No compression or turn-end retain runs. Only the
   access-controlled versioned session may hold that context, with the full tag union and flag;
   no shared files or long-term memories are updated. The trusted hub filter excludes the session
   on loss of access (§8.4.5). The UI shows "No memory or summary saved; the transcript remains subject to access checks, export and deletion".
4. Turns with `taint` set never retain automatically into any bank. A tainted item can reach `u:`
   only through an explicit user action ("remember this").

### 8.4.4 Checked at every reuse

On **every read and write**, including queued retries, the hub checks the current principal,
operation, caller context and target scope. Resolve provenance and current source ACLs for all
inputs before dispatch and verify each result before use. For new items, derive and bind the
provenance record and non-empty ACL before making the item visible. Reject unauthorized writes;
never trust a client-supplied tag set or an earlier authorization. Revocation also blocks reuse
of project data while team membership remains unchanged.

ACL tags are evaluated **at every reuse**, never only at write time. Reuse includes every recall,
every UI read, every proposal display, every restore and every export. Losing a group, leaving a
team or losing access to a source object hides the affected items on the next reuse. Before
search results (including counts and snippets), recall, session reuse or any other read, the hub
resolves the full versioned lineage, checks current groups with the IdP and reauthorizes each
source against its authority. Session refresh, cached grants and backup-time ACLs never suffice.
Missing lineage, deletion, revocation, timeout or unavailable authority denies the item and all
descendants before disclosure. A deleted source removes its node and every incident edge from
every read; traversal returns only authorized nodes and never their hidden degree, path count or
neighbour ids. A derived item stays hidden unless a steward-published version has an independent,
non-erased source; a former link never reveals existence. A restore cannot release data until this
check succeeds; test each deleted source separately, then the graph and search APIs, and require
zero hidden counts, hits, snippets, links or edges.

Apply the [§13.6.6 deny gate](13-operations-and-recovery.md#1366-deny-journal-and-protected-head)
before use. Recheck after asynchronous work and at delivery, including autocomplete, facets,
counts, citations, stale cards, SSE replay, cached exports and prompt assembly. Do not reveal
existence through an old ID, title, link or different count. A group or source loss after a
permitted probe still blocks showing its result. Break-glass cannot override an erasure.

### 8.4.5 Restore

Only a **trusted filter inside the hub** may inspect an original snapshot for restoration. This is
an internal integrity and selection operation, not a user read, export or broader worker grant.
No pod (including `restore`), browser or job receives original archives, storage credentials,
original download handles or excluded bytes. The filter has no unfiltered delivery endpoint.

1. Pin the agent, wake, epoch and head `(generation, manifest_sha256)`. Verify the hub signature,
   canonical digest, parent and referenced archive generations. Verify both archive sizes and
   hashes, safe paths, format and the signed entry index against hub lineage before extracting
   data in isolated hub staging ([chapter 6](06-hermes-lifecycle.md)). Reject invalid signatures,
   ambiguous paths, unindexed entries, inconsistent digests and incomplete structural coverage.
2. For each session, summary, checkpoint reference, file and dependency resolve the original
   principal and caller context. Apply §8.4.4 to source IDs and versions with current ACLs and
   deletion records. Exclude denied and unknown entries and all descendants, including indexes,
   cached summaries and links to excluded targets. If dependencies cannot be separated, withhold
   the entire affected unit; fail the wake if a safe boundary cannot be established. Never use a
   team administrator or service account as a substitute reader. Missing authority is not allow.
3. Build fresh `home` and `work` archives solely from admitted entries; regenerate sidecars and
   indexes. Replace excluded `MEMORY.md` or `USER.md` only with a separately reauthorized earlier
   version or an empty file. Do not copy raw cache pages, padding, file names or metadata of
   exclusions. Record excluded IDs and reasons without content in restricted audit. Sign a new
   canonical view manifest binding agent, wake, epoch, expiry, source generation and manifest
   digest, filter version, digest of the canonical exclusion record, retained provenance digest,
   and output sizes and digests. Keep the exclusion record in the hub, not the pod.
4. Issue authenticated, wake-only handles to the signed **view** (TTL per [§5](05-identity-and-security.md)). Apply §8.11 to
   every transfer, including retries and ranges, against the view's retained lineage. Recheck
   head, wake, identity, exclusion binding and current permissions before the first byte. A stale
   handle is denied, never redirected or silently rebound. Invalidate and rebuild on a change;
   reject stale registration and discard staged bytes. Expire staging and handles on successful
   wake registration, cancellation, invalidation or expiry, whichever comes first. A GET does not
   consume a handle: allow authenticated resume and ranges within that same window, no renewal.
   Init verifies the signed binding and output digests before unpacking. Session reuse and resume
   still require fresh checks; the view is neither a durable grant nor a replacement head.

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
   delegated call `(chain_id, call_id, target_agent_id)` bound to the original caller
   (immutable `call_id` across retries, new for each second or parallel logical call;
   [chapter 7](07-team-agents-and-tasks.md)). The bank of that state is
   `ta:<agent>/<ctx>`, and every item in it carries the tag `ctx:<ctx>` in addition to the context
   tag set.
2. **Private per caller context.** The turn token claim `mem` of a team-agent turn contains exactly
   one `ta:` bank, the one of the current caller context. Each adapter rejects
   any other `ta:` bank and any tag filter without `ctx:<ctx>` before contacting the provider.
   A different principal, or the same
   principal in another conversation, gets a different `ctx` and cannot read this state.
3. **Never served to another user.** `ta:` never appears in the `mem` claim of a personal agent, of
   a member's agent, or of a delegated target other than a fresh scope for that call. The UI shows
   a caller their own contexts under the team agent and shows nothing to other members. Platform
   admins see opaque context ids and total bytes only; never hidden-item counts, because a count
   reveals existence. Reading the content is `memory.read_foreign` break-glass.
4. **The only path to shared memory** is a proposal (8.6). A team agent may create a proposal from
   its `ta:` state on behalf of the caller principal. The proposer field then names both the agent
   and the principal. Review shows the consented excerpt and authorized ACL diff only.
   Nothing from `ta:` reaches `t:` without the §8.6.1 reviewer publishing a specific version.
5. **Lifetime.** A caller context expires 30 days after its last turn (setting
   `memory.taContextTtl`). Expiry deletes the bank through scoped deletion. When the
   principal leaves the team or is revoked, all contexts of that principal across the team's agents
   are logically deleted within 15 minutes of departure under healthy authorities. Oban reconciles
   all context owners against the IdP even without activity or SCIM (poll at least every 10 minutes,
   allow five for suppression). On outage deny reuse immediately, alert on missed deadline and
   reconcile before reopening. Track physical deletion separately (§8.10).
6. **Engine sessions follow the same split.** A team agent keeps one Engine session per caller
   context ([chapter 7](07-team-agents-and-tasks.md)). Bind every cache, prompt, summary,
   checkpoint, restored view and file to that context. A tag does not isolate shared writable
   files, environment, process state or sockets. Team shell is disabled (§6). Never reuse a
   private home or work tree across callers; discard residual state and withhold the next turn
   if a clean boundary cannot be proved. Context expiry or departure blocks reuse immediately,
   independently of asynchronous deletion.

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

For every queue entry, detail, edit, rebase and decision compute one **reviewer**: the current
steward unless the human proposer (including an agent's principal) is that steward, then the
team's designated admin. Only if both offices coincide use a distinct platform admin. Require
current team membership, project and evidence rights and scoped `memory.approve` even for a
substitute. No further fallback: missing or ineligible reviewer leaves the proposal waiting.
Reject self-decision (`self_approval_forbidden`). Recompute under the assignment and proposal
version fences at commit; a former reviewer loses access immediately. Own-proposal access never
grants reviewer powers. In team promotion below, “steward” means this reviewer, not a second vote.

### 8.6.2 Proposal lifecycle

| State | Meaning | Next | Who |
|---|---|---|---|
| `submitted` | created by a member or by an agent on a principal's behalf; PII check and similarity search done | `in_review`, `withdrawn`, `expired` | proposer, hub |
| `in_review` | the reviewer opened the consented version | `rebase_needed`, `published`, `rejected`, `withdrawn`, `expired` | steward, proposer |
| `rebase_needed` | the target item changed after the proposal was based on it (`base_version` < current) | `in_review` (after rebase), `rejected`, `expired` | hub (detects), proposer or steward (rebases) |
| `published` | the hub wrote version *n* into `t:` | terminal | hub, on steward publish |
| `rejected` | the steward rejected it with a reason (required, ≥ 10 characters) | terminal | steward |
| `withdrawn` | the proposer withdrew it | terminal | proposer |
| `expired` | 14 days without a decision (setting `memory.proposalTtl`) | terminal | hub (Oban job) |

Binding rules:

1. A proposal records `target` (`t:<team>`, project restriction if applicable, and item id or "new"), `base_version`,
   `value` (the proposed text, ≤ 2,000 characters), `kind` (`fact`, `decision`, `convention`),
   `sources` (versioned `memory_id` list), the source ACL (union of the source tags), `taint`, `pii_findings`
   and `similar_items` (up to five authorized similar `t:` items, with ids and versions).
2. **Publish is version-bound.** `POST /api/v1/memory/proposals/{proposal_id}:approve` carries
   `expected_version` (the target's current version) and `proposal_version`. The hub writes version
   `expected_version + 1` of the target in one transaction with the proposal state change. If the
   target changed in the meantime, the hub writes no target version and returns `precondition_failed`, and
   a still-open stale proposal moves to `rebase_needed`. Never change a terminal decision.
   Require `base_version = expected_version = current` and an open `in_review` state.
3. **Consent is limited to the proposer's own contribution.** Require the human proposer's
   explicit release before reviewer display. Bind consent in provenance to proposal version,
   excerpt digest, sources, audience and exact released conditions. UI submission may include
   consent; agent submission waits for `:consent` privately. Only on this excerpt subtract the
   proposer's own container `user:`/`ctx:` predicates; retain even identical upstream conditions.
   Source records remain private. On reuse check original lineage for denies and all
   unreleased conditions, not access to the private container. Recheck consent and require reviewer confirmation
   `acl_widening_confirmed: true` on publication. Refuse `pii`, foreign team or upstream conditions not met by every
   target member (`acl_widening_denied`). Never expose protected sources to the reviewer.
4. **Publication preserves provenance.** Each `t:` version retains immutable input IDs, versions,
   `derived_from`, and all inherited conditions including `src:` and `group:`; add `team:<team>`
   and any narrowing tags. Apply 8.4.4 even if all members qualified at publication. Editing or
   paraphrasing never removes dependencies. A sanitized replacement requires a new proposal,
   independent permitted sources and steward review of the diff for protected content. Keep the
   rejected proposal ID as an audit link only. If independence is uncertain, retain the original
   lineage and restrictions or reject; a rewrite label is not evidence.
5. **Rejected, withdrawn and expired proposals are never recalled.** Proposals live in hub
   tables only, and only a published version is retained into `t:`.
6. Edit and rebase CAS the current `proposal_version` and target head; increment the proposal
   version, invalidate old decisions and consent, rerun lineage, ACL, PII and similarity checks
   and require fresh consent before resuming review. Present the exact target-to-proposal diff.
   Reject stale version or consent without mutation. A changed request needs a new key.
7. Every transition is an audit event with the proposal id, versions, actor and reason.
8. Commit the approved body, lineage, CAS, decision, idempotency result and projection outbox in
   one Hub transaction **before** adapter retain. Index only committed versions, idempotently by
   scoped ID/version; recheck authority and head on retry. No precommit provider write or orphan
   removal by a competing attempt. Pending projection is not a saved adapter result (§8.14).

### 8.6.3 Before/after visibility (B03 test)

The binding test of B03 is part of the acceptance (8.15). Member A's personal agent learns a fact,
and A proposes it. Before the steward decides, member B's agent recalls nothing of it from any
bank, and B's UI shows nothing. After a rejection, the same holds. After a publish of version *n*,
B's authorised agent recalls exactly the published value of version *n*, cites `t:<team>` version *n*, and
receives nothing from A's `u:` or from the proposal's sources. The same test is run with a team
agent: A's caller context in `ta:` stays invisible to B before and after the decision.

## 8.7 Recall, budget and ranking

The Engine calls `POST /v1/memory:recall`. The hub intersects the token's scopes with current
rights, the task or agent profile and any narrower request. It queries those scopes in parallel
through the port, verifies each hit (§8.4.4), then merges, ranks and trims the context.

- **Budget is a cap, not an automatic allocation.** Recall never exceeds 1,600 tokens (personal
  600, team including projects 600, organisation 400) on top of `MEMORY.md`/`USER.md`. Those are maxima for the banks
  the turn is allowed to query; a personal turn does not automatically inject the team bank or
  organisation pages every turn. Team recall is included only when the turn's task scope or agent
  profile includes it and its ACL passes. A relevance threshold applies, so "nothing relevant"
  costs 0 tokens. `reflect` requires adapter support and an explicit tool call.
- **Ranking:** governed (`t:`, `o-pages`) above learned (`u:`, `ta:`, `o:`); team above personal
  for team topics; then relevance; then recency.
- **Citations:** every hit returns `memory_id`, bank, version and a citation URI
  (`memory://t/<team>/<item>@<version>`, `knowledge://<domain>/<page>@<version>`). The Engine passes
  citations into the answer. The UI links them back to the item and version.
- **Latency:** merged recall p95 ≤ 300 ms. After 800 ms the turn continues without recall and the
  event `memory.recall_skipped` is emitted ([chapter 14](14-performance-and-quality.md)).
- **Taint:** recalled items with `taint` set mark the turn tainted ([chapter 5](05-identity-and-security.md)).

**Pilot measurement of protected turns.** Apply [ADR-0019 §9](../adr/0019-review-items-and-v1-guards.md#9-stateless-chat-pod-only-for-code-rejected).
Never weaken protection to improve the metric.

## 8.8 Memory API

The runtime-facing endpoints use the turn token and the conventions of
[chapter 4](04-planes-and-contracts.md#44-conventions-shared-by-every-hub-contract). Mutations go
through the epoch check (`Kumoren-Hub-Epoch`, `Kumoren-Session-Epoch`). The memory API is also a
caller of `POST /internal/v1/mutations:authorize` for retain, propose and forget.

| Method and path | Auth | Request | Response | Errors |
|---|---|---|---|---|
| `POST /v1/memory:recall` | turn token | `query`, `step_seq`, optional `banks` (subset of the claim) | `hits` (text, `memory_id`, bank, version, citation, tags digest), `tokens_used` | `token_expired`, `forbidden`, `memory_unavailable` |
| `POST /v1/memory:retain` | turn token, `Idempotency-Key: <turn_id>:<step_seq>` | `items` (text, kind, `source_ref`), `context_tags` | `memory_ids` | `stale_epoch`, `forbidden`, `invalid_request`, `memory_unavailable` |
| `POST /v1/memory/proposals` | turn token, `Idempotency-Key` | `target`, `base_version`, `value`, `kind`, `sources` (no agent consent) | `proposal_id`, state | `forbidden`, `stale_epoch` |
| `POST /v1/memory/files:mirror` | turn token | `file` (`MEMORY.md`, `USER.md`), digest, `context_tags` | `200` | `forbidden` (protected context, 8.4.3) |
| `GET /api/v1/memory/facts?bank=&q=&after=` | session | — | facts with provenance | `forbidden`, `memory_unavailable` |
| `PUT /api/v1/memory/facts/{memory_id}` | session, `Idempotency-Key` | corrected `value`, `expected_version` | new `memory_id` (correction) | `precondition_failed`, `forbidden` |
| `POST /api/v1/memory/facts/{memory_id}:forget` | session, `Idempotency-Key` | — | tombstone, `undo_until` | `forbidden`, `memory_unavailable` |
| `POST /api/v1/memory/facts/{memory_id}:restore` | session, `Idempotency-Key` | `expected_version` | new authorized version | `not_found`, `forbidden`, `precondition_failed`, `memory_unavailable` |
| `POST /api/v1/memory/proposals` | session, `Idempotency-Key` | runtime proposal fields plus optional explicit release (§8.6.2) | `proposal_id` | `forbidden` |
| `GET /api/v1/memory/proposals?team_id=&state=&after=` | session | — | queue (§8.6.1 reviewer) or own proposals (member) | `forbidden` |
| `GET /api/v1/memory/proposals/{proposal_id}` | session (reviewer or proposer; filter each field) | — | proposal, diff, source ACL vs target ACL, similar items | `forbidden`, `not_found` |
| `POST /api/v1/memory/proposals/{proposal_id}:rebase` | proposer or reviewer session, `Idempotency-Key` | `proposal_version`, `base_version` (current target) | new `proposal_version` | `forbidden`, `precondition_failed` |
| `POST /api/v1/memory/proposals/{proposal_id}:open` | reviewer session, `Idempotency-Key` | consented `proposal_version` | `in_review` | `forbidden`, `precondition_failed` |
| `PATCH /api/v1/memory/proposals/{proposal_id}` | reviewer session, `Idempotency-Key` | `value`, `proposal_version`, `expected_version` | new `proposal_version` | `forbidden`, `precondition_failed`, `invalid_request` |
| `POST /api/v1/memory/proposals/{proposal_id}:consent` | proposer session, `Idempotency-Key` | §8.6.2 release binding | receipt | `forbidden`, `precondition_failed` |
| `POST /api/v1/memory/proposals/{proposal_id}:approve` | session (reviewer), `Idempotency-Key` | `expected_version`, `proposal_version`, `acl_widening_confirmed`, optional narrowing tags | published item and version | `forbidden`, `self_approval_forbidden`, `precondition_failed`, `acl_widening_denied`, `steward_unassigned` |
| `POST /api/v1/memory/proposals/{proposal_id}:reject` | reviewer session, `Idempotency-Key` | `proposal_version`, `reason` | state | `forbidden`, `invalid_request`, `precondition_failed` |
| `POST /api/v1/memory/proposals/{proposal_id}:withdraw` | session (proposer) | — | state | `forbidden` |
| `GET /api/v1/memory/contexts?agent_id=` | session | — | the caller's own `ta:` contexts (sizes, last use) | `forbidden` |
| `DELETE /api/v1/memory/contexts/{ctx_id}` | session | — | `202` | `forbidden` |
| `POST /api/v1/me/export` | session | `include` (list) | `export_id` | `forbidden` |
| `DELETE /api/v1/me/data` | session, re-authentication | `confirm` | erase job id | `forbidden` |

These rows mirror the [error catalogue of chapter 4](04-planes-and-contracts.md#49-error-catalogue).
Recall never fails a turn with `memory_unavailable`: the Engine skips recall and the turn
continues.

| Code | HTTP | Meaning | `retry` |
|---|---:|---|---|
| `memory_unavailable` | 503 | the configured memory service cannot answer | `after` |
| `acl_widening_denied` | 403 | publishing would expose content whose source ACL the team does not satisfy | `never` |
| `steward_unassigned` | 409 | the team has no steward; nothing can be published | `never` |


## 8.9 Conflicts, staleness and supersession

- **Personal (`u:`).** The hub may invoke provider consolidation on one isolated, freshly
  authorized source set only. Disable background consolidation: a validator callback is not a
  security boundary. Skip the run if isolation or full lineage is unavailable. Retain, reflect
  and consolidation inference use only an approved route and a sublimit of the single root
  reservation with the original payer ([§10](10-models-and-compute.md)); no independent agent
  allowance. Background work needs its own authorized root. Without coverage skip inference.
  A correction from the person invalidates the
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
- **Concurrency.** Serialize competing publications by target CAS (§§8.6.2, 8.12), including
  different proposals for the same item and reviewer changes.

## 8.10 Forget, deletion and erasure

| Action | Who | Scope | Effect | Time |
|---|---|---|---|---|
| Forget a fact | the person (own `u:`); the caller (own `ta:` context) | one item | tombstone; hidden from recall and search immediately; undo within 24 h (`memory.forgetUndoWindow`); then adapter document/memory delete, which cascades to observations derived from it; provenance record deleted | immediate hide, purge ≤ 24 h + 1 h |
| Delete a caller context | the caller; hub on expiry or departure | one `ta:` bank | scoped delete (Hindsight bank delete); sidecar sessions with that `ctx:` tag dropped at the agent's next restore | ≤ 15 min |
| Retire a team item | steward | one `t:` item | `valid_until` = now; not recalled; kept in history | immediate |
| Delete a team item | steward with team admin | one `t:` item, all versions | delete all indexed versions via the port (Hindsight item tag); no Git body for a fact; invalidate dependent pages under §8.12 | ≤ 1 h |
| Leave a team | IdP (group removed) | all team scopes | team banks removed from the next turn token; the person's `ta:` contexts in the team deleted; items tagged `team:<t>` hidden from the person's own `u:` recall (not deleted: the person's own facts derived from team data are kept, but invisible while the tag is unsatisfied) | next heartbeat (≤ 30 s) for running turns; ≤ 15 min for deletion |
| Erase personal data (right to be forgotten) | the person; platform admin on request | person | personal bank `u:` deleted; all the person's `ta:` contexts deleted; snapshot chain of the personal agent purged; conversation record and its index deleted; documents whose provenance names the person as source deleted; proposals by the person anonymised (proposer replaced by "former member") if published, deleted if not; export archives deleted; audit entries kept without content | ≤ 24 h; backups age out per `backup.retention` |

Binding rules:

1. Forget has no undo window during erasure. Erasure is final.
2. Suppress and purge personal material and dependent versions across all scopes, including
   `ta:`, Git and search. No steward exception. Keep only content-free anonymised decision
   metadata and independently sourced, nonpersonal team content (§8.4.4).
3. Publish the **logical tombstone** under [§13.6.6](13-operations-and-recovery.md#1366-deny-journal-and-protected-head)
   before acknowledging forget, expiry, scope deletion or erasure. Do not wait for a scheduled
   purge. Block reads, new derivatives, queued retains and delayed results immediately, including
   during the undo window. Keep an ID-only suppression record after provenance deletion. Apply
   it to restored and imported data before serving, even if the provider is offline. Never edit
   backups or count an expired current object as proof of purge.
4. The hub alone uses S3. Its ordinary identity cannot retrieve or purge historical versions.
   Scope restore to `ListBucketVersions` on the bucket with a prefix condition and
   `GetObjectVersion` on authorized objects; scope purge to prefix-limited `ListBucketVersions`
   and `DeleteObjectVersion` for every version and marker. Verify an empty version listing before
   reporting erasure. A separate hub probe exercises write, overwrite, historical read, delete
   marker and complete cleanup only under a disposable test prefix. Verify both versions and the marker are gone; diagnose each denied action separately.
5. The UI states on the forget and erase dialogs that forgetting does not remove what people have
   already read or copied (8.4.6).
6. Only explicit `:restore` may undo a forget. Lock the matching tombstone and check original
   deadline, owner, current context, all source rights and absence of a covering erasure or newer
   denial. Require surviving verified material; otherwise refuse. Create one new authorized version
   with provenance under a new ID; do not remove the old deny or revive descendants, old handles
   or queued jobs. Serialize with purge and erasure; erasure covers replacement IDs too. Neither
   PITR nor a replayed request extends the deadline or recreates a lost undo.

## 8.11 Export

`POST /api/v1/me/export` produces one archive (JSON plus files) with conversations, snapshots,
files, `u:` facts with provenance, the person's own `ta:` contexts, proposals made by the person,
artifacts and skill pins ([chapter 2](02-roles-and-journeys.md)). Rules:

- The archive contains only items readable **at export time and delivery**. A user may still erase
  their whole bank without reading it. Export independently sourced personal facts after team
  departure, never the team-derived ones or redaction markers for them. Omit inaccessible
  items, identifiers and counts. Team (`t:`) and organisation content is not personal export
  data. Include citations only if independently readable; omit inseparable protected entries.
- Encrypt the archive at rest and delete it after seven days. Its manifest binds every entry to
  immutable source IDs, versions and `acl_tags`. Issue a **hub handle** (TTL per [§5](05-identity-and-security.md)), not an S3 URL.
- **Protected reads** (also workspace bundles, restores, job inputs, outputs and logs): bind the
  handle to the caller, purpose and object version. Before every GET, retry or range request the hub
  authenticates the reader, checks current object rights and rechecks every contributing source
  under 8.4. Reject a missing manifest, revoked right or unreachable source before sending any
  bytes of the bundle. Stream through the authenticated API with `Cache-Control: no-store`, never
  redirect to storage. Recheck at chunk boundaries and abort on loss of authority. Workers use their scoped identity and the original principal, not a broader
  service grant; a job presents `job:<job_id>` bound to that job, principal, purpose and object
  version. For wake, the protected object is the filtered view (§8.4.5), not its inaccessible source archive. Even source-independent transfers use the hub.
- Require `data.export` for the personal archive and `memory.export` for bank data. Erasure
  requires `data.erase`; foreign bank export additionally requires `memory.read_foreign` break-glass.

## 8.12 Organisation knowledge layer

The organisation level follows the **Unity Catalog ontology idea**: knowledge is organised in
**domains**. Each domain has an owner, a domain steward and **governed assets** (pages) with
explicit lifecycle and lineage. Kumoren takes only the vocabulary and the governance model. It
runs no catalog service and imports no code.

- **Learned snippets (`o:<domain>`).** Connectors (wiki, git repository, glossary) sync source
  documents into snippets, each tagged with the source ACL (`src:<system>:<object>` and the groups
  the source requires). A source document stays in its system; snippets link back. Apply the
  cumulative sync guard below.
- **Governed pages (`o-pages`).** A page has owners, a steward, a visibility (domain readers, plus
  optionally named agents), snippets with citations and a version history. Page states are
  `draft`, `in_review`, `published`, `superseded`, `audit_only` and `archived`. At most one version of
  a page is `published`. Publication follows the staged commit and pointer switch below. A version
  can be kept as `audit_only`: readable in history, never recalled.
- **Drafts.** `knowledge.create_draft` is available to agents as a tool, and the UI offers "Propose
  change". Drafts are visible to authorized owners and assigned reviewers only and are never recalled.
- **Citations.** A citation URI names a page or snippet **and a version**. If a cited version is
  missing, deleted or forbidden, omit it and dependent content uniformly. Only an independently
  authorized steward may see an unresolved reference in repair tools, URI rights checked separately.
- **Stewardship (v1).** At domain registration the platform admin assigns an owner; the owner
  assigns one current human domain steward by versioned, audited Hub configuration (§5). Require
  a distinct reviewer for the author's draft; if absent, revoked or conflicted, block publication
  until reassignment. Team work proposed to a domain enters as a draft, not as a `t:` write.
  Apply §8.6.2 consent and source restrictions; a team-only source cannot become public.

### Platform Knowledge Layer — K01–K07

This is a Hub contract, not an agent skill. [Design sources](../references.md): Unity Ontology
informs domain types and actions, LLM Wiki incremental pages and lint, GBrain hybrid lookup and
history. None supplies authorization. Keep four separate scopes: private agent working memory
(`u:` or caller-isolated `ta:` under §§8.2–5), project, team and organisation. Project is a
Hub namespace requiring both team and project membership, not a new shared memory bank. No implicit upward read,
union of private banks or ingestion of conversations. Cross-scope publication requires a reviewed
proposal and preserves all source restrictions. Team and project pages have scope-qualified IDs,
use the same PostgreSQL/Git lifecycle below and require the §8.6.1 reviewer plus page permissions
and current scope access. They are not organisation grants or team fact writes. Private memory is
not a shared page store. The three §8.2 ownership levels do not collapse these four access scopes.

Page audience is a separate versioned policy: (domain reader OR explicitly named authenticated
agent) AND scope and delegated authority AND **all** §8.4 source conditions. Naming an agent
never supplies its principal's missing rights. Carry the audience predicate as an ACL reference
on every derivative (include it in `acl_digest`); intersect policies, never flatten OR into tags.

[Component map](03-components.md): K01 pages and domains; K02 lifecycle and interfaces;
K03 connector sync; K04 Git bodies; K05 typed ontology; K06 incremental rebuild and lint;
K07 hybrid retrieval and history.

**Authority and updates.** Hub PostgreSQL stores `(scope, domain, schema_version)` with owner,
installer-defined types, stable term IDs and aliases, allowed relation endpoints and action names.
Objects have immutable scoped IDs independent of names, owner and external source keys. Edges
carry type, scoped endpoints, claim version and ACL references; index both `(scope, from, type, to)`
and `(scope, to, type, from)`. Claims retain effective and recorded intervals, supersession,
source revision, locator and digest, importer, review and policy references. Operation bindings
select existing tools only; §5 grants, approvals and dispatch checks still apply.

1. Schema changes require owner approval, typed diff and migration on a shadow version. Check
   dangling endpoints, lost constraints, grants and compatibility; replay concurrent deltas, then
   CAS the head. Reject stale writers. Roll back only after replay and ACL validation, else fence.
2. Connector envelope: scope, domain, source, object, ordered revision, digest, expected source
   epoch and watermark, idempotency key, operation and evidence. Under one source fence replay
   identical deliveries once, quarantine conflicting digests for the same revision and reject
   stale epoch/watermark by CAS. A newer revision with identical bytes still advances provenance
   and rechecks ACLs. Require authoritative reread if ordering is uncertain. First advance the
   epoch and deny affected claims, edges and transitive citations until lineage is complete.
   Under the domain lock accumulate distinct removals from a fixed verified inventory across
   connectors and syncs. Above 75% of that baseline refuse destructive changes and alert the
   owner; only explicit owner reconciliation of a verified inventory resets the baseline. Never
   defer denial or mandatory erasure; quarantined claims remain unavailable.
   Validate new typed assertions and evidence; conflicting values stay flagged and unavailable as
   settled truth until steward resolution. Missing freshness proof fails closed. Rebuild only affected
   linked drafts using reverse citations, visited IDs and a durable work queue. Lint broken links,
   stale revisions, unsupported statements and contradictions on change and nightly.
3. Review evidence, diff, audience and freshness. Before CAS push immutable Markdown to a
   private Git staging ref and verify durable readback by commit, path, blob ID and content
   digest. Failure leaves the published head unchanged. In one Hub transaction recheck reviewer,
   source epochs, rights and draft version; CAS page and claim heads, bind the verified Git
   reference, supersede prior versions and write an indexing outbox. Git supplies bytes only;
   no direct reader access. Failed CAS leaves an invisible orphan. Missing or mismatched bytes
   block display. Apply projection events monotonically by scoped head generation, including
   tombstones; reject late writes, verify current head before serving. Rebuild Hindsight/pgvector
   from approved heads. Until indexed use authorized exact lookup or report incomplete, never
   substitute an older answer.

#### Knowledge v1 operation registry

This table alone defines HTTP and MCP discovery for native and third-party clients. HTTP uses
`POST /api/v1/knowledge/{operation}` with a structured body unless a path is shown. MCP exposes
`knowledge.<operation>` only for rows marked **both** (transport column); same schemas, handlers and
policy. Discover by OpenAPI and MCP `tools/list`, filtered by client grants; discovery grants no
object access. Intersect current principal, client, agent and delegation (§5) on every operation.

| Operation | Transport | Required action | Input → result |
|---|---|---|---|
| `list_domains` | both | `knowledge.read` | scope → visible domains and schema versions |
| `get` | both | `knowledge.read` | scoped ID, optional version → object and evidence |
| `search` | both | `knowledge.read` | query, filters → ranked hits |
| `neighbors` | both | `knowledge.read` | ID, direction, types → adjacent objects and edges |
| `impact` | both | `knowledge.read` | ID, direction, types → bounded evidence subgraph |
| `history` | both | `knowledge.read` | ID → authorized versions and diffs |
| `usage` | both | `knowledge.read` | page ID → independently visible usages |
| `create_draft` | both | `knowledge.draft` | page, body, evidence, audience → draft ID and version, never activation |
| `submit_feedback` | both | `knowledge.read` + `knowledge.draft` | object version, comment, evidence → scoped receipt |
| `review` | HTTP session only | `knowledge.publish` | assigned reviewer opens draft version → `in_review`, pinned digest |
| `publish` | HTTP session only: `POST /api/v1/knowledge/pages/{id}:publish` | `knowledge.publish` | reviewed draft version → new head |
| `restore` | HTTP session only | `knowledge.publish` | revalidated historical version → new head via same review |
| `audit_only` | HTTP session only | `knowledge.publish` | version → history-only status; invalidate dependents |

Page submission enters `draft`; only the assigned human reviewer can open it for review.
Publish only that revision. Archive on retirement, without making old links point to successors.
Writes bind an idempotency key, scope, payload digest and expected base version (zero for new).
Store feedback in Hub with author, target, lineage, ACL, time and status; reviewer-only triage,
no recall. Gap analytics and queue are later. Publish, restore and audit-only require a fresh interactive
human reviewer step-up bound to operation, digest, audience and versions; consume once at CAS.
Reject agent, PAT and delegated calls even for a steward. Restore never redirects old citations.

Reads bind scope, optional as-of and opaque cursor to caller, query, snapshot and policy epoch.
Return versioned objects, permitted edges, claim intervals, citations, freshness and an opaque
snapshot handle. No raw global revision or cursor offsets. Screen 15 uses this registry.

Filter before ranking or expansion and again on delivery: intersect principal, client, scope,
endpoints, edge, evidence and all derivative policies, even for history. Fuse authorized lexical
and embedding lists by reciprocal rank, tie by stable ID. If adapter cannot prefilter, use scoped
SQL lexical lookup only. No hidden counts, ranking hints, path shortcuts or existence errors;
missing and forbidden look alike. Recheck current source authorization online, deny on outage,
close revoked subscriptions, invalidate cursors and caches. Tombstone first on deletion, remove
edges, vectors, fragments, rendered copies and derived assertions, purge Git history where required
by §8.10; verify removals and replay tombstones before reopening restores. Never rely on RLS alone.

**Acceptance and cost.** I3 exercises denial with synthetic records; I6 requires all below before
G1. Apply [§10](10-models-and-compute.md) to all inference including indexing: platform-funded
root for connector work, sublimits under the existing root for interactive work. Defer on
exhaustion, never defer revocation. No unmetered LLM rebuild.

- KL-1: A ingests a changed source twice. After review B finds the current fact and exact proof
  by object without A's retelling. C lacks source rights: no edge, fragment, hint or count. Revoke
  B with stale vectors, open stream and old cursor; repeat via third-party API and MCP and after
  restore. Require zero disclosure; swap memory adapter and repeat. Deliver an old index event
  after a newer CAS and after deletion; neither may regress proof. Race two connectors, change
  revision without changing bytes and split removal into 60% then 60% of the remainder: block
  the second purge, hide both sets. Fail Git push and race publication: no dangling head.
  Compare discovery with the table. Deny delegated publish/restore and direct MCP invocation,
  owner-only or missing steward approval, reused step-up and missing read grant. Publish with
  the assigned steward, restore and verify unchanged historical citation bytes or uniform denial.
  Test domain reader and named agent separately, unrelated agent denied; revoke one source and
  deny both including derivatives. Repeat project page checks after loss of project alone.
- KL-2: a fresh external agent with no conversation history evaluates disabling a data mart via
  both HTTP and MCP. Require identical impact on the same in-bound snapshot.
  `depends_on` from mart through models and collections to experiments. Compare the authorized
  evidence subgraph (each node and edge once with cited revision, not enumerated paths)
  with a fixture; retain alternate predecessors even for visited nodes. Include diamond, cycle, removed edge and conflicting
  revision. Answers describe authorized scope only, never certify global absence.
- KL-3: breadth-first traversal over a single PostgreSQL snapshot. Batch live ACL checks before
  expansion and delivery; use indexed authorized adjacency (partition by access policy and merge
  only admitted streams, with current evidence checks). Never page a raw edge list then filter.
  Recheck returned paths and dependencies against current heads and rights; invalidate the whole
  result and cursor on relevant changes, not unrelated writes. No stitching across snapshots.
  Visit scoped IDs once; count only distinct authorized edges. Stable order by depth then scoped
  IDs. Stop at four hops, 500 nodes, 2,000 authorized edges or 1 MiB encoded output. Only further
  visible work sets `incomplete`; no pagination around these bounds. Never infer absence.
  Enforce a separate hard cap of 2,000 examined edges across all batches, including repeats
  and discarded candidates. Seek only admitted partitions; use exact transactional per-stream
  counts for remaining visible work at the boundary, not a 2,001st probe. If counts cannot
  be trusted, fail closed. Instrument examined rows and reject a plan scanning hidden prefixes.
  Separately cap physical work by bounded SQL batches, statement timeout, resource quota and a
  500 ms end-to-end deadline including online checks. On physical exhaustion or uncertain
  authorization fail closed with generic unavailability, no partial graph, reason, cursor or
  truncation flag. Count failures against the target, not as fast empty successes.
  Compare identical visible graphs with and without 2,000 hidden edges ordered before the first
  visible neighbor. Require equal status, evidence, ordering, cursor presence/continuation,
  sizes and completeness (normalize opaque nonces); even a systematic timeout difference fails
  the gate. Repeat near each logical limit. Test layered diamonds, delete between batches and
  revoke before delivery: no mixed path or stale replay. Cycle detection alone cannot bound fanout.
  Before G1 compare cold/warm reads at 20 concurrent clients over 100k objects, 1M edges and a
  50k-degree hub with concurrent updates. Target p95 ≤500 ms for in-bound queries, deterministic visible-prefix parity on the wide hub and exact in-bound fixture
  parity, zero leaks; measure truncations, write lag, CPU, storage and rebuild time. These are
  targets, not measurements. Only after repeat failure on tuned PostgreSQL benchmark a derived
  graph index on identical traces; require parity, revocation and restore tests, passing latency
  and owner-approved operating cost before a new ADR. Keep PostgreSQL as authority.

## 8.13 Screens

![Personal memory](mockups/13-memory.png)

**Screen 13 — Personal memory.** *Role:* a member, on their own bank `u:<user>` only. *Shows:* the
facts the agent remembers, with fact text, source (turn number, document and version, or an
operation key), creation time, confidence and per-row actions. Also shown: a "Proposals to team"
panel (pending with the reviewer named, published this quarter, rejected with reasons, and each
proposal's state such as "rebase needed" or "in review"); a "What the agent may read" panel (the
personal bank read/write, the team bank `t:` read, published knowledge pages only, other users
none); and the notice that forgetting does not unread text people have already read. *Actions:*
correct a fact, forget a fact (undo for 24 h), propose a fact to the team, search facts, open the
steward queue (link, eligible reviewer only). *API calls:* `GET /api/v1/memory/facts?bank=u:{user}&q=&after=`,
`PUT /api/v1/memory/facts/{memory_id}` (correct, `expected_version`),
`POST /api/v1/memory/facts/{memory_id}:forget`, `POST /api/v1/memory/facts/{memory_id}:restore`,
`POST /api/v1/memory/proposals`, `GET /api/v1/memory/proposals?state=&after=` (own proposals).
*States:* **loading** — "reading facts from bank u:…" with skeleton rows; **empty** — "no facts
yet — memory fills as you work with your agent"; **error/denied** — opening a team item tagged for
a narrower group, or a deleted or unknown item, returns the identical `not_found` status, body and
metadata, and no hidden count. On `memory_unavailable`, hide cached
results and disable correction. Offer forget only if the hub can authorize and commit the
logical tombstone; distinguish pending physical deletion from successful suppression.
**Recovery** — explicit undo within the window shows the new version, source and audit ID.

![Steward queue](mockups/14-steward.png)

**Screen 14 — Steward queue.** *Role:* the §8.6.1 reviewer per proposal; managed grants use
separate §5 rights. Members can inspect their own proposals outside the queue. *Shows:* the
queue of proposals (facts, knowledge snippets) and managed grant requests of team tools, ordered by
staleness and then by age; for the selected proposal: id, proposer and source bank, target
(`t:<team>` and the version to be written), the proposed value, a version diff against the current
target, authorized source references, a **source ACL vs target ACL** table (who can read, which agents) and the
warning that source permissions still apply after publication, and a reject
reason field. *Actions:* rebase onto the current version, edit the value, publish version *n*,
reject with reason, open a managed grant request ([chapter 5](05-identity-and-security.md)).
*API calls:* `GET /api/v1/memory/proposals?team_id=&state=&after=`,
`GET /api/v1/memory/proposals/{proposal_id}`, `POST /api/v1/memory/proposals/{proposal_id}:open`,
`POST /api/v1/memory/proposals/{proposal_id}:rebase`,
`PATCH /api/v1/memory/proposals/{proposal_id}` (new version, proposer must renew consent),
`POST /api/v1/memory/proposals/{proposal_id}:approve` (`expected_version`, `proposal_version`,
`acl_widening_confirmed`), `POST /api/v1/memory/proposals/{proposal_id}:reject`. *States:*
**loading** — "rebasing proposal against current version…" while a rebase runs; **empty** — "no
proposals waiting — the queue is clear"; **error/denied** — an unauthorized decision receives
`403 forbidden`; a publish racing a change of the target
returns `precondition_failed`, the screen says "version conflict — nothing was written" and moves
the proposal to `rebase_needed`; `acl_widening_denied` shows only authorized reasons and offers
an independently sourced replacement. **Recovery** — after rebase and renewed consent submit the
new version with a new key. Retry an unchanged request with the same key for one result.

![Knowledge page](mockups/15-knowledge.png)

**Screen 15 — Knowledge page.** *Role:* domain readers see only authorized published versions;
authorized owners and steward see drafts; only the eligible human reviewer publishes; a member may propose a change. *Shows:* page title,
status and version, owners, steward, visibility (members and named agents), last update, snippets
each with citations to source pages or tool results (with versions), the version history (current,
audit only, superseded, draft) and "used by" (agents that cite the page, with their state, for
example a suspended service agent). *Actions:* read, follow a citation, propose a change (creates a
draft), publish a draft (steward), mark a version `audit_only`, restore an earlier version
(steward). *API calls:* [Knowledge v1 registry](#knowledge-v1-operation-registry), including
`get`, `history`, `create_draft`, `review`, `publish`, `audit_only`, `restore` and `usage`.
*States:* **loading** — "rendering page and
citation index"; **empty** — "no snippets — this page is a draft with no published content";
**error/denied** — missing, forbidden and deleted versions return identical not-found status,
body and metadata, no owner, URI or hints. Compare UI/API/MCP including stale cursor and restore;
**recovery** — the
steward restores an earlier version after an accidental publish, the restored text becomes a new
version, and existing citations remain pinned; updating them requires a reviewed revision.

## 8.14 Failure modes

An outage never redirects reads or writes to another engine or to working files. Report a
queued retain as pending, never as saved. Reject an adapter that lacks required controls at
startup; absence of optional capabilities alone is not a failure.

| Failure | Detection | Behaviour |
|---|---|---|
| Configured service down or slow | recall timeout 800 ms; health check | turns continue without recall (`memory.recall_skipped`); retain is queued in an Oban job keyed by `Idempotency-Key` and retried only against the original adapter after fresh authorization; UI shows `memory_unavailable`; a verified hub tombstone can still block reuse; purge remains pending |
| Hindsight validator extension missing or older than the hub expects | hub startup check of the extension version | the hub refuses to send memory requests; postflight fails ([chapter 12](12-installation.md)) |
| Request to Hindsight not signed by the hub | `TenantExtension` | refused and logged; alert |
| Connector or IdP unavailable | live check on every read and write | deny affected writes; hide affected items and derivatives, including cached results |
| Group change during a turn | heartbeat re-evaluation ([chapter 4](04-planes-and-contracts.md#452-rules)) | new turn token without the bank; the next recall excludes the items |
| Protected write to unmanaged files | pre-write gate §8.4.3 | deny before file or tool access; sidecar catches unexpected changes as a second check, quarantine and audit |
| Steward revoked mid-review | IdP check | queue becomes unowned; `steward_unassigned` on publish; team admin notified |
| Publish fails or projection stalls | §8.6.2 transaction and outbox | rollback produces no retain; after commit retry only the winning version, never delete by contested ID/version |
| Erasure interrupted | erase job state | job resumes by step; each step is idempotent |
| Backup restore or redelivery | restore drill | enforce the independent deny head and §13.8.3 replay barrier before any retry or delivery; missing proof blocks use |

Additional failure controls for §8.15: race two edits of the same item under expected version
CAS (one wins; a stale edit cannot overwrite or resurrect a tombstone). Race connector refresh
with revocation (no publication under an old ACL). Apply §8.6.1 even on queued retries.
Test a crash after each erase step:
commit a deny tombstone and scoped work list in Hub first, retry each store by deletion ID,
verify absence in Hindsight, object storage and derived projections, and report pending until
all receipts exist. Preserve suppression across restore and retained backups (§13).

## 8.15 Acceptance

1. **B03, personal path.** Member A proposes a fact. Before the decision, member B's agent recall
   and B's UI return nothing of it. After rejection, the same holds. After publish of version *n*,
   B's authorised agent recalls exactly the value of version *n* with citation `t:<team>@n`, and nothing from
   A's `u:` bank.
2. **B03, team agent.** A and B talk to the same team agent in separate conversations. B's turns
   cannot read any item of A's caller context. Forge A's `ta:` bank in B's turn: the hub
   adapter denies before any provider call. Alternate A → B → A, restart, wake and delegate.
   Inspect prompts, process state, files, search and restore streams for cross-context markers;
   require none and no team shell, even with a warm cache. Run two parallel calls to one target in one
   chain with distinct secret markers. Retry each: same call and context, no second execution
   or cross-marker. Remove an idle member without SCIM; verify suppression by the deadline.
3. **B03, single path.** No API, connector or agent tool writes into `t:` except the §8.6.1 reviewer
   publish. Verified by attempting a retain into `t:` with each credential type and getting
   `forbidden`.
4. **B04, compression.** A personal agent reads a team document; only a separable team segment is compressed; the person
   is removed from the team's group. At the next turn, recall from `u:` returns no fact derived
   from that document, and the compressed summary is not in the model context.
5. **AT-B04, mixed restore.** Commit one generation containing an ordinary personal session and
   a team-protected session with a summary and a distinctive test marker. Revoke team access and
   wake. Verify the ordinary session survives, the other session, summary and marker are absent
   from `KUMOREN_HOME`, and capture the decoded hub-to-init stream to prove no forbidden bytes
   reached the pod. Check the exclusion audit and signed source/view binding. Reject tampered
   generation, exclusions or digest. Revoke after handle issue: GET, retry and range return no
   bytes. Repeat with an unavailable source: exclude its data or fail closed, never allow.
6. **B04, isolated session.** Attempt compression of inseparable protected and personal input:
   set `no_persist` before dispatch; zero compressor calls, summary writes, retain calls or bank
   writes. Separately restore a historical mixed summary after revoking either input; exclude
   the whole unit and descendants. Give Engine `group:A` and Hub `src:B`, revoke each alone:
   no search, export or restore; unknown lineage denies. Try writing `/work` then forwarding
   the file in the same step: no bytes written or sent.
7. Every item in every bank has a provenance record with a non-empty `acl_tags`; a write without
   tags is refused with `invalid_request`.
8. Publishing a proposal whose source ACL includes another team's tag is refused with
   `acl_widening_denied`; only an independently sourced replacement can omit that restriction.
   On a separate allowed source publish while all qualify, then remove B from the source group but not the team.
   Search, recall, history, export and restore from a pre-removal backup expose nothing to B.
   Repeat with the source down and a warm cache. An eligible reader succeeds after recovery.
   Issue two handles before revocation. Read one successfully; revoke, then try the unused handle,
   retry the first and request a range before expiry. Expect zero bytes for all three, also on
   source outage and for workspace and job downloads. A different reader cannot reuse either link.
9. Publish with a stale `expected_version` writes nothing and returns `precondition_failed`; the
   proposal shows `rebase_needed`. Race two edits: one succeeds; stale approval or missing new consent
   fails. For target v4 publish v5 only with `expected_version=4`, independently of draft version.
   Race two eligible approvals with distinct keys: one commit, one `precondition_failed`, one
   indexed document even after crashes before commit and after retain. Switch reviewer mid-review:
   old reviewer denied. Steward author cannot decide; only eligible team admin substitutes, or
   platform admin when both offices coincide. Reject nonmember, unrelated admin and self.
10. Forget hides a fact immediately. Explicit authorized undo inside the window creates one
    new version with provenance. PITR inside undo exposes nothing; race undo with erasure and
    repeat after expiry. Check physical deletion of expired originals and derived observations
    separately from logical denial, including provider outage and late retain completion.
11. Erasure leaves no searchable fact, file or conversation of the person; published proposals show
    "former member" in content-free decision history. Attempt steward retention of personal
    text and restore old Git and adapter backups: no searchable copy or caller-private marker.
12. Export excludes inaccessible metadata and content. Revoke after build: the old handle,
    retries and ranges deliver zero bytes. Before revocation resume an interrupted authorized wake download,
    then revoke between chunks and verify termination. Across personal chats retain and export
    an independent personal fact but not a restricted derivative after team departure.
13. A connector sync that would remove more than 75 % of a domain's snippets is refused.
14. With the configured service stopped, chat turns still complete, and recall is reported as skipped.
15. Run the protected-turn pilot gate in [ADR-0019 §9](../adr/0019-review-items-and-v1-guards.md#9-stateless-chat-pod-only-for-code-rejected), including undersampling.

### Shared adapter contract tests

Run the same suite against Hindsight and each candidate adapter before enabling it. Apply the
access, lifecycle and outage cases above to every adapter, plus these checks:

- Round-trip a scoped retain, retry with the same key, recall once with the original citation,
  correct, export and delete. Verify version conflicts, cascade deletion and isolation of other
  scopes. Reject missing provenance, forged scope and writes without source rights.
- Give two team members different project rights. Only the authorized member can propose and
  recall project content. Revoke project access alone: reads, derived hits and queued writes
  are denied. Verify no personal or caller-private content crosses scopes.
- Exercise a provider without native banks or `reflect`: isolation still holds, no tool is
  advertised and no second service is called. Test supported `reflect` under §8.9. Check that
  unrelated or below-threshold hits add zero tokens and relevant hits respect §8.7.
- Interrupt recall and retain. Verify the deadline, skipped event and no false write success;
  recovery retries once logically. Switch configuration to an empty service: no automatic copy,
  fallback or redirected retry. Session history, checkpoints and task state remain intact.
- Run the pinned Hindsight integration before enabling it. Bypass the optional operation callback
  in a fixture; assert zero provider calls for a forged bank, missing tenant or stale group.
  Attempt direct unauthenticated access and background work. Check no unauthorized output,
  hidden model traffic or charge; allowed foreground inference uses §10, holding the maximum on
  unknown cost. Inject an out-of-scope hit and revoke between retrieval and rendering. Check
  snippets, suggestions, counts, prompt, cards, SSE, export and ranges against an empty control.
- Run [§13.12](13-operations-and-recovery.md#1312-acceptance) with the actual adapter, including
  loss after tombstone ACK, pending writes and revoked source access. A test double or an
  unavailable validator callback cannot establish production isolation.

## 8.16 Decision records

- [ADR-0024: Private team-agent state, single steward, derived-data ACL](../adr/0024-private-team-agent-state-single-steward.md) — created by this chapter, closes B03 and B04.
- [ADR-0020: Memory layer](../adr/0020-memory-layer.md) — typed memory port, levels, carriers, first adapter and Unity ontology verdict.
- [ADR-0023: Synchronous delegation v1](../adr/0023-synchronous-delegation-v1.md) — memory dimension of the rights intersection.
- [ADR-0028: Workspace snapshots: two archives](../adr/0028-workspace-snapshots-two-archives.md) — `home` archive carrying the session tag sidecar.
- [ADR-0022: Background start check and revocation](../adr/0022-background-start-check-and-revocation.md) — group re-reads that trigger ACL changes.
- [ADR-0019: Review items and v1 guards](../adr/0019-review-items-and-v1-guards.md) — pod-per-agent premise measured by 8.7.
- [ADR-0035: Provenance modes for every component](../adr/0035-provenance-modes.md) — labels of 8.1.
