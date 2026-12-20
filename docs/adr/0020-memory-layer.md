# ADR-0020: Memory as a separate layer: three levels, two carriers, governed promotion

> Post-probe amendment to `5d6d9df`: §8 and ADR-0038 own the replaceable MemoryPort boundary. Provider comparison is evaluation only, not a second engine.

Status: proposed (20 December 2026). Details: [architecture.md, section 18](../architecture.md#18-memory-layer).
Refines the memory part of [ADR-0004](0004-state-in-postgres.md) and section 1.6.

## Context

Personal agents need continuity between turns without depending on a live pod.
The hub records sessions and checkpoints. The engine keeps working notes and
skill data in its private home. A company platform also needs shared memory and
organisation knowledge that is governed (someone owns it, it has a source and
an access rule). The project owner asked for memory as its own layer with
levels, carriers, flows, conflict handling, privacy and operations, and named
Databricks Unity Ontology (16 December 2026) as the model for the
organisation level.

Facts checked on 20 December 2026:

- Hindsight (`vectorize-io/hindsight`, now Hindsight AI) v1.3.3 of
  2026-12-18, MIT. PostgreSQL + pgvector. Banks; retain / recall / reflect;
  observations, mental models, pages; documents with tags; per-document delete
  that removes every memory extracted from it; bulk delete by tag; memory
  invalidate and update; bank export, import and clone; bank aliases; audit log
  API; webhooks; Prometheus metrics. Extension points: `TenantExtension`
  (authenticate a request, pick a PostgreSQL schema), `OperationValidatorExtension`
  (accept or reject retain/recall/reflect with the request identity),
  `MCPExtension`, `LLMRequestExtension` (model per bank and operation). Runs
  with local models: Telegram's Dictator runs it with ONNX
  `multilingual-e5-small` embeddings and a FlashRank reranker, no cloud calls.
- Unity Catalog OSS `ontology` branch: Apache-2.0, Java 17+ server built with
  sbt, Hibernate on H2/PostgreSQL/MySQL; 100 commits between 2 and 16 December
  2026 by about 15 authors; diverged from `main` (12 ahead, 111 behind); not in
  any release (latest release v0.8.0 of 2026-12-10 is from `main`).

## Decision

### KUM-MEMORY-PORT

The hub uses a typed Gleam `MemoryPort` for long-term memory. The first
built-in adapter calls the [Hindsight](https://github.com/vectorize-io/hindsight)
API. To use another service, implement the port, pass the shared
[contract tests](../spec/08-memory-and-knowledge.md#815-acceptance) and select
that adapter in configuration. Neither the core nor the Engine changes.
Kumoren builds no memory engine. Switching adapters does not migrate data;
transfer and verification are separate operator actions.

Scoped retain, recall, correction, deletion and export are mandatory. Native
banks and `reflect` are optional capabilities. A bank name below identifies a
logical access scope, not a required storage primitive. Adapters must enforce
isolation even without native banks. The hub owns policy and context selection;
the service owns extraction, indexing and retrieval. Session history, task
state and checkpoints remain authoritative in their own systems, never in recall.

### Levels

| Level | Owner | Holds | Written by |
|---|---|---|---|
| Personal | one user `(iss, sub)` and their personal agent | preferences, facts about the user's work, decisions the user made, personal skills | the personal agent, the user |
| Team | a team (or a project inside it) | conventions, decisions, gotchas, runbooks, team skills, approved team agent experience | approved promotions; team skills via the skills hub |
| Organisation | domain stewards | definitions, rules, policies, glossary, metric meanings, links to data; documents from wikis and repositories | connectors (learned tier); stewards (governed tier) |

### Carriers

1. **Working memory** in `KUMOREN_HOME=/home/agent/.kumoren`: `MEMORY.md`,
   `USER.md` and non-executable `skills/` data, subject to protection rules
   in [ADR-0024](0024-private-team-agent-state-single-steward.md). Only eligible
   data travels in snapshots. Local SQLite `state.db` is disposable; deleting it
   cannot erase history, change permissions or reset a checkpoint.
2. **The configured memory service is the long-term store** for personal and team memory and for
   the learned tier of the organisation level, behind the port. Hindsight runs as a shared
   service with its own database and role in the platform PostgreSQL cluster.

**Governed organisation knowledge** (pages, domains, stewards, drafts,
feedback, gaps) lives in hub tables in PostgreSQL, is versioned in git
("knowledge as code") and indexed through the port for read-only search.

### Access path

Agent pods never call a memory service directly. Kumoren Engine calls the
hub's memory API with the turn token. On every read and write, including
retries, the hub checks the principal, operation, scope, provenance and current
ACLs of all sources. Missing lineage or uncertain rights deny access. The hub
queries only relevant authorized scopes in parallel, verifies each hit before
ranking and trimming to budget, and records usage and audit events.

Hindsight runs with a Kumoren
`TenantExtension` that accepts only hub-signed requests and an
`OperationValidatorExtension` that refuses any bank, tag filter or operation the
hub did not put into the request's claims. Hindsight is therefore a backend,
not a second authorization system.

### Banks and rights

| Bank | Readers | Writers |
|---|---|---|
| `u:<user>` personal | the user's personal agent; the user in the UI | the personal agent (retain), the user (edit, forget) |
| `ta:<agent>/<ctx>` private working state | that agent in the bound caller context; the caller in the UI | the same agent in that context; sharing requires steward-approved promotion |
| `t:<team>` team governed | team members' agents and team agents | the hub only, after a steward approves a proposal |
| `t:<team>` restricted by `project:<id>` | team readers with current project access and source rights | the hub only, after the team steward approves that project version; proposers and reviewers need project access |
| `o:<domain>` organisation learned | everyone signed in, filtered by the source ACL tags of each document | connectors only |
| `o-pages` organisation governed | everyone who can see the domain (drafts: owner and stewards) | the hub, when a steward publishes a page |

`Authorizer.check(principal, action, resource)` with actions `memory.read`,
`memory.retain`, `memory.propose`, `memory.approve`, `memory.forget`,
`memory.export`, `memory.read_foreign` (break-glass). PostgreSQL row-level
security protects the hub's own memory tables (proposals, pages, provenance,
audit). Hindsight's tables are upstream schema, so RLS is not added there;
isolation is the validator plus a separate database role, and a schema per
team (`TenantExtension`) for installs that want physical separation.

### Flows

- **Personal to team: explicit, never automatic.** The agent calls
  `memory.propose(team, text, sources)` or the user presses "share with team".
  The hub stores a versioned draft with provenance (author, source facts, session,
  taint flag) and runs a similarity recall against the team bank so the steward
  sees duplicates and contradictions. The designated team steward approves a specific
  version, edits or rejects; only approval retains into `t:<team>`. Project
  restrictions survive publication and derivation. Unanswered drafts expire after 14 days.
- **Team skills:** a personal skill is proposed to the team through the skills
  hub (registry model of [ADR-0016](0016-registry-in-hub-postgres.md), section 1.3): immutable versions, label
  pointers (`default`, `canary`), evals as a gate, rollback by moving the
  pointer. Agents of the team receive the new digest on their next wake or
  through the hub watch stream while awake.
- **Organisation:** connectors sync wikis, glossaries and repositories into
  `o:<domain>` with source ACLs as tags (learned, "bronze"). An agent or person
  can draft a page; a domain steward publishes it (governed, "gold"). Snippet →
  draft page is a promotion, the same act as personal → team.

### Conflicts and staleness

- Personal: isolated consolidation where supported; a user correction calls
  invalidate on the old memory, then retain. No silent overwrite of history.
- Team and organisation: no automatic supersession. A contradicting proposal is
  shown with the governed item it contradicts; the steward supersedes it
  explicitly (`valid_until`, `superseded_by` on the hub record; the old
  indexed document is deleted, the record stays for audit).
- TTL by category: `gotcha` and `incident` 30 days unless pinned; `decision`
  and `convention` require review at 180 days and expire if undecided for
  another 30 days; personal facts have no TTL.
- Ranking: governed above learned, team above personal for team topics, then
  relevance (the Unity "OntoRank" rule).
- Recall budget per turn: 1,600 tokens (personal 600, team including projects 600, organisation
  400) plus eligible `MEMORY.md`/`USER.md` notes (about 1,300 tokens at the
  default limits). A minimum relevance threshold; nothing relevant means 0
  tokens. If supported, `reflect` is an explicit tool, never on the hot path.
  The model manages working context. Summaries retain the intersection of
  source ACLs; compaction neither grants retain permission nor deletes full
  results or audit records. Isolate mixed sessions when separation fails.

### Privacy and security

- **Prompt injection:** a turn that read untrusted input (web, mail, external
  tickets, documents from outside the company) is tainted. A tainted turn requires explicit user consent
  to retain into the personal bank (tagged `taint:untrusted`) but cannot propose
  to team or organisation memory without a visible "derived from untrusted
  input" mark on the steward's card; connectors never take instructions, only
  text. Publishing governed content requires a human decision.
- **Leaving a team:** membership comes from the IdP at login and from the
  hub; the next turn token (1–5 minutes) omits the team's banks.
  Existing tokens and handles never bypass checks at reuse.
  What the person contributed stays with the team (it was approved), attributed.
- **Losing access to a source:** every organisation snippet carries the ACL of
  its source document as tags; recall filters by the principal's groups on
  every call, so a person who loses access to a source stops seeing knowledge
  derived from it on the next read, including restore and export. Unknown ACLs deny access.
  Disable autonomous consolidation. The hub schedules isolated
  runs on one authorized ACL set at a time (chapter 8); absent enforceable
  isolation, skip consolidation. Tags alone do not enforce this boundary.
- **Right to be forgotten:** one hub operation deletes the personal bank, the
  workspace snapshot chain, the conversation record and every team or
  organisation document whose provenance names the person and was not
  explicitly kept by a steward; purge derived embeddings too.
  Backups age out within their retention window, which the privacy notice
  states.
- **Export:** the hub rechecks source ACLs and packages permitted bank data,
  filtered workspace contents and eligible hub rows as one archive.
- **Audit:** every recall that touches a bank the principal does not own
  (team, team agent, organisation) is a usage row with bank ids per turn;
  every break-glass read of someone's personal bank is an audit event and a
  notification to that person.
- **PII:** personal banks may hold the owner's personal data; proposals to
  team and organisation memory run a PII check and show findings to the
  steward.

### Unity Ontology: verdict

Of the three options (run Unity Catalog OSS with the `ontology` branch; take
only the model and MCP contract on top of the memory port and PostgreSQL; do not take
it), we **take the model and the MCP contract** and do not run the component:

| Idea | Taken | How in Kumoren |
|---|---|---|
| (a) two tiers: learned snippets, governed pages; agents only draft | yes | `o:<domain>` learned bank, pages table with `DRAFT → PUBLISHED`; `knowledge.create_draft` never publishes; the same rule for personal → team |
| (b) rights inherited from the source | yes, stricter | ACL tags from the source document, checked on every recall; Unity OSS checks only linked tables and shows a snippet without table links to everyone |
| (c) provenance; governed above learned | yes | provenance on every record; ranking rule above |
| (d) MCP contract for any agent | yes | hub MCP server `knowledge`: `search`, `get`, `create_draft`, `submit_feedback`, `list_domains`; feedback is stored (Unity OSS only logs it) |
| (e) stewardship by domain, cited-knowledge metrics, gap queue | yes, v1.1 | stewards per domain; citations counted from tool results; unanswered searches become a gap list |
| (f) knowledge as code | yes | pages exported to and imported from a git repository; changes by merge request |
| (g) RDF / OWL / OKF | later | Turtle export of pages; OKF only when the format is published |
| sync fail-safe (refuse to delete > 75 %) | yes | same rule in our connectors |

Running Unity Catalog OSS is rejected for v1: a second JVM service with its own
identity and permission model, an unreleased branch that diverges from its own
`main`, keyword-only search, and its permission rule follows tables, not
documents. What would change the verdict: a customer that already runs Unity
Catalog for its data, and agents whose main work is SQL over governed tables;
then Kumoren connects to it as an external MCP server (ADR-0006), it does not
embed it.

### Alternatives

| Store | Version, license | Multi-tenant, ACL | Delete a person's data | Self-hosted without cloud | Verdict |
|---|---|---|---|---|---|
| **Hindsight** | v1.3.3 (2026-12-18), MIT | banks, tags, tenant and validator extensions | delete bank; delete documents with their memories; bulk delete by tag | yes; local embeddings and reranker | **first adapter** for its bank and validator interfaces |
| Mem0 | `mem0ai` 2.2.1 (2026-09-25), Apache-2.0 | scoping by `user_id`/`agent_id`/`run_id` filters | delete by id and by user | yes (FastAPI + pgvector, optional Neo4j) | runner-up; less structure (no pages, no observations) |
| Graphiti (Zep) | `graphiti-core` 1.0.1 (2026-12-17), Apache-2.0 | `group_id` partitions | delete episodes and groups; graph cleanup is manual | needs Neo4j, FalkorDB or Neptune, not PostgreSQL | rejected: a second stateful database; bi-temporal idea taken |
| Zep server | Zep's graph engine is a cloud service; the repository holds examples | — | — | no | rejected: not self-hostable |
| Letta | `letta` 0.34.12 (2026-10-12), Apache-2.0 | per agent | per agent and passage | yes | rejected: an agent runtime competing with Kumoren Engine, not a memory backend |
| Own layer on pgvector | — | full control, RLS | exact | yes | rejected: no in-house memory engine, even as a fallback |

Decider in the spike: 50 recall questions from real sessions, precision@5 and
p95 latency of merged three-scope recall. Compare Hindsight with an external
baseline; target at least 15 % better precision within the latency SLO (threshold proposed by external review; an assumption to
revisit after the spike).

### Operations

Each adapter needs a verified backup and restore procedure. The following
storage, upgrade and cost details describe the Hindsight deployment.

- Backup: the Hindsight database is part of the platform PostgreSQL backup,
  verified by restore (section 11). Workspace restores use only the hub-filtered view (ADR-0028).
- Upgrades: Hindsight migrations run as a separate step before the new image,
  like the hub's. Changing the embedding model is a re-embed into a new bank
  version behind a bank alias, then an alias switch; the old bank is dropped
  after a week.
- Cost for 1,000 users (400 daily active, 22 working days), an estimate on
  assumptions to be replaced by pilot measurements: about 15 extracted
  facts per active user per day → about 130,000 facts a month, 1.6 million a
  year; with 384-dimension local embeddings about 6 KB per fact with index and
  metadata → about 10 GB a year plus 3 GB of source text. Extraction and
  consolidation: about 10,000 input tokens per active user per day for
  extraction → about 88 million a month, doubled for consolidation → about
  180 million tokens a month; at hypothetical $0.10
  to $1.00 per million that is $20 to $200 a month, or a share of an in-house
  model. Embeddings with a local model cost CPU only.
- SLO: merged recall p95 ≤ 300 ms measured at the hub; after 800 ms the turn
  continues without recall. Retry queued retains idempotently against the same
  adapter after reauthorization. Never bypass authorization, switch engines
  on failure or report an unconfirmed write as saved.

## Rejected

- Memory only in `KUMOREN_HOME`: no team or organisation level, no deletion
  across agents.
- Moving `MEMORY.md`/`USER.md` into the service (one personal carrier): would
  couple working notes to service availability. The two carriers have
  different jobs: pinned working memory versus long-tail recall.
- Automatic promotion of personal facts to the team (Google AI Mode suggested
  auto-merging low-risk facts): the owner's rule is "explicit, through review";
  automatic promotion is also the main prompt-injection path.
- Team knowledge only as Markdown in git (Google AI Mode's v1 cut): kept for
  governed organisation pages; for team memory the approval card in the UI is
  the product, a merge request per fact is too heavy for non-engineers.
- Agents calling the service directly with a bank id: the earlier in-house hub
  trusted a client-supplied bank id; this is the failure we design against.

## Consequences

- One upstream memory service to operate; Hindsight has metrics, migrations
  and an admin CLI.
- The hub owns memory authorization, provenance, the promotion queue, the
  knowledge MCP server and connectors; estimated at 3–5 k lines.
- Deletion and export are hub operations spanning snapshots, the configured service and hub
  tables; they are tested as one.

## Platform knowledge decision — §8.12

All clients use one Hub knowledge contract. PostgreSQL owns versioned ontology, facts,
ACLs and publication pointers; Git owns immutable page bodies, not grants or direct activation.
Imports including merged changes are proposals. Search and graph accelerators are discardable.
No extra graph service in v1, shared personal memory, or new memory engine. The §8.12 impact
and revocation tests are required even when the memory adapter changes.
