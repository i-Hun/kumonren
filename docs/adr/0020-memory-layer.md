# ADR-0020: Memory as a separate layer: three levels, two carriers, governed promotion

Status: proposed (20 December 2026). Details: [architecture.md, section 18](../architecture.md#18-memory-layer).
Refines the memory part of [ADR-0004](0004-state-in-postgres.md) and section 1.6.

## Context

Hermes is valuable because it accumulates: it rewrites `MEMORY.md` and
`USER.md`, keeps every session in `state.db`, evolves its own `skills/` and
talks to a long-term memory plugin. All of that is files in `HERMES_HOME`,
which ADR-0001 keeps in a persistent workspace per agent. A company platform
adds two things Hermes does not have: memory shared by a team, and
organisation knowledge that is governed (someone owns it, it has a source and
an access rule). The project owner asked for memory as its own layer with
levels, carriers, flows, conflict handling, privacy and operations, and named
Databricks Unity Ontology (16 December 2026) as the model for the
organisation level.

Facts checked on 20 December 2026:

- Hermes `MemoryProvider` hooks: `prefetch`, `sync_turn`, `on_session_end`,
  `on_pre_compress`, `on_memory_write`; built-in limits `memory_char_limit`
  2,200 and `user_char_limit` 1,375 characters (`hermes_cli/config_defaults.py`).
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

### Levels

| Level | Owner | Holds | Written by |
|---|---|---|---|
| Personal | one user `(iss, sub)` and their personal agent | preferences, facts about the user's work, decisions the user made, personal skills, session history | the personal agent, the user |
| Team | a team (or a project inside it) | conventions, decisions, gotchas, runbooks, team skills, team agent experience | approved promotions; the team agent into its own bank; team skills via the skills hub |
| Organisation | domain stewards | definitions, rules, policies, glossary, metric meanings, links to data; documents from wikis and repositories | connectors (learned tier); stewards (governed tier) |

### Carriers

1. **Hermes built-in memory stays as is**, in `HERMES_HOME` inside the
   workspace snapshot: `MEMORY.md`, `USER.md` (small, always in the prompt),
   `state.db` (sessions, compression), `skills/` (personal and evolved skills).
   It is the agent's working memory and travels with the snapshot.
2. **Hindsight is the long-term store** for personal and team memory and for
   the learned tier of the organisation level, as one shared service of the
   platform (its own database in the platform PostgreSQL cluster, its own role).
3. **Governed organisation knowledge** (pages, domains, stewards, drafts,
   feedback, gaps) lives in hub tables in PostgreSQL, is versioned in git
   ("knowledge as code") and indexed into a read-only Hindsight bank for
   search.

### Access path

Agent pods never call Hindsight. `kumoren-runtime` installs a Hermes memory
provider that calls the hub's memory API with the turn token; the hub resolves
the banks the principal may use, runs the recalls in parallel, merges and cuts
them to budget, and writes audit events. Hindsight runs with a Kumoren
`TenantExtension` that accepts only hub-signed requests and an
`OperationValidatorExtension` that refuses any bank, tag filter or operation the
hub did not put into the request's claims. Hindsight is therefore a backend,
not a second authorization system.

### Banks and rights

| Bank | Readers | Writers |
|---|---|---|
| `u:<user>` personal | the user's personal agent; the user in the UI | the personal agent (retain), the user (edit, forget) |
| `ta:<team-agent>` team agent experience | agents of that team; team members' agents with `memory.read` on the team | the team agent |
| `t:<team>` team governed | team members' agents and team agents | the hub only, after a steward approves a proposal |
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
  The hub stores a draft with provenance (author, source facts, session,
  taint flag) and runs a similarity recall against the team bank so the steward
  sees duplicates and contradictions. A team steward approves, edits or rejects;
  only approval retains into `t:<team>`. Unanswered drafts expire after 14 days.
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

- Personal: Hindsight consolidation and observations; a user correction calls
  invalidate on the old memory, then retain. No silent overwrite of history.
- Team and organisation: no automatic supersession. A contradicting proposal is
  shown with the governed item it contradicts; the steward supersedes it
  explicitly (`valid_until`, `superseded_by` on the hub record; the old
  Hindsight document is deleted, the record stays for audit).
- TTL by category: `gotcha` and `incident` 30 days unless pinned; `decision`
  and `convention` no TTL but a review date (180 days); personal facts no TTL,
  compaction by Hindsight consolidation.
- Ranking: governed above learned, team above personal for team topics, then
  relevance (the Unity "OntoRank" rule).
- Recall budget per turn: 1,600 tokens (personal 600, team 600, organisation
  400) plus Hermes' own `MEMORY.md`/`USER.md` (about 1,300 tokens at the
  default limits). A minimum relevance threshold; nothing relevant means 0
  tokens. `reflect` is a tool the agent calls, never on the hot path.
  Hermes context compression stays as upstream (`on_pre_compress` lets the
  provider save what compression drops).

### Privacy and security

- **Prompt injection:** a turn that read untrusted input (web, mail, external
  tickets, documents from outside the company) is tainted. A tainted turn can
  retain into the personal bank (tagged `taint:untrusted`) but cannot propose
  to team or organisation memory without a visible "derived from untrusted
  input" mark on the steward's card; connectors never take instructions, only
  text. Nothing writes team or organisation memory without a human decision.
- **Leaving a team:** membership comes from the IdP at login and from the
  hub; the next turn token (1–5 minutes) no longer carries the team's banks.
  What the person contributed stays with the team (it was approved), attributed.
- **Losing access to a source:** every organisation snippet carries the ACL of
  its source document as tags; recall filters by the principal's groups on
  every call, so a person who loses access to a source stops seeing knowledge
  derived from it on the next turn. Disable autonomous consolidation. The hub schedules isolated
  runs on one authorized ACL set at a time (chapter 8); absent enforceable
  isolation, skip consolidation. Tags alone do not enforce this boundary.
- **Right to be forgotten:** one hub operation deletes the personal bank, the
  workspace snapshot chain, the conversation record and every team or
  organisation document whose provenance names the person and was not
  explicitly kept by a steward; deletion of embeddings is deletion of rows.
  Backups age out within their retention window, which the privacy notice
  states.
- **Export:** Hindsight bank export plus the workspace snapshot plus hub rows,
  as one archive.
- **Audit:** every recall that touches a bank the principal does not own
  (team, team agent, organisation) is a usage row with bank ids per turn;
  every break-glass read of someone's personal bank is an audit event and a
  notification to that person.
- **PII:** personal banks may hold the owner's personal data; proposals to
  team and organisation memory run a PII check and show findings to the
  steward.

### Unity Ontology: verdict

Of the three options (run Unity Catalog OSS with the `ontology` branch; take
only the model and MCP contract on top of Hindsight and PostgreSQL; do not take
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
| **Hindsight** | v1.3.3 (2026-12-18), MIT | banks, tags, tenant and validator extensions | delete bank; delete documents with their memories; bulk delete by tag | yes; local embeddings and reranker | **chosen**; Hermes already has a Hindsight provider |
| Mem0 | `mem0ai` 2.2.1 (2026-09-25), Apache-2.0 | scoping by `user_id`/`agent_id`/`run_id` filters | delete by id and by user | yes (FastAPI + pgvector, optional Neo4j) | runner-up; less structure (no pages, no observations) |
| Graphiti (Zep) | `graphiti-core` 1.0.1 (2026-12-17), Apache-2.0 | `group_id` partitions | delete episodes and groups; graph cleanup is manual | needs Neo4j, FalkorDB or Neptune, not PostgreSQL | rejected: a second stateful database; bi-temporal idea taken |
| Zep server | Zep's graph engine is a cloud service; the repository holds examples | — | — | no | rejected: not self-hostable |
| Letta | `letta` 0.34.12 (2026-10-12), Apache-2.0 | per agent | per agent and passage | yes | rejected: an agent runtime competing with Hermes, not a memory backend |
| Own layer on pgvector | — | full control, RLS | exact | yes | rejected for v1: extraction, consolidation and ranking are the hard part; kept as the fallback if the spike shows Hindsight adds no precision |

Decider in the spike: 50 recall questions from real sessions, precision@5 and
p95 latency of the merged three-bank recall, Hindsight against a 150-line
pgvector baseline. Keep Hindsight if it is at least 15 % more precise within
the latency SLO (threshold proposed by external review; an assumption to
revisit after the spike).

### Operations

- Backup: the Hindsight database is part of the platform PostgreSQL backup,
  verified by restore (section 11). Snapshots carry `HERMES_HOME`.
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
  continues without recall (recall fails open; authorization never does).

## Rejected

- Memory only in `HERMES_HOME`: no team or organisation level, no deletion
  across agents.
- Moving `MEMORY.md`/`USER.md` into Hindsight (one personal carrier): would
  change Hermes memory semantics, which ADR-0014 keeps. The two carriers have
  different jobs: pinned working memory versus long-tail recall.
- Automatic promotion of personal facts to the team (Google AI Mode suggested
  auto-merging low-risk facts): the owner's rule is "explicit, through review";
  automatic promotion is also the main prompt-injection path.
- Team knowledge only as Markdown in git (Google AI Mode's v1 cut): kept for
  governed organisation pages; for team memory the approval card in the UI is
  the product, a merge request per fact is too heavy for non-engineers.
- Agents calling Hindsight directly with a bank id: the earlier in-house hub
  trusted a client-supplied bank id; this is the failure we design against.

## Consequences

- One more Python service (Hindsight) to operate; it has metrics, migrations
  and an admin CLI.
- The hub owns memory authorization, provenance, the promotion queue, the
  knowledge MCP server and connectors; estimated at 3–5 k lines.
- Deletion and export are hub operations spanning snapshots, Hindsight and hub
  tables; they are tested as one.
