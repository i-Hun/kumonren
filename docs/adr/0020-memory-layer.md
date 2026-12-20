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

These are ownership levels. For the four access scopes and the project subset see
[§8.12](../spec/08-memory-and-knowledge.md#812-organisation-knowledge-layer).

### Carriers

1. **Working memory** in `KUMOREN_HOME=/home/agent/.kumoren`: `MEMORY.md`,
   `USER.md` and non-executable `skills/` data, subject to protection rules
   in [ADR-0024](0024-private-team-agent-state-single-steward.md). Only eligible
   data travels in snapshots. Local SQLite `state.db` is disposable; deleting it
   cannot erase history, change permissions or reset a checkpoint.
2. **The configured memory service is the long-term store** for personal and team memory and for
   the learned tier of the organisation level, behind the port. Hindsight runs as a shared
   service with its own database and role in the platform PostgreSQL cluster.

**Governed pages** across team, project and organisation use the platform decision below;
they do not require a new memory carrier.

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

[§8.2](../spec/08-memory-and-knowledge.md#82-levels-carriers-and-banks) defines the bank matrix.
[§8.4](../spec/08-memory-and-knowledge.md#84-acl-model-and-derived-data-closes-b04) applies even to
the owner and to export. RLS protects Hub rows, not upstream tables. Enforce isolation in the
Hub adapter with a separate database role, authenticated tenancy and validator defense in depth;
per-team schemas are optional, never the authorization boundary.

### Flows

- **Personal to team: explicit, never automatic.** The agent calls
  `memory.propose(team, text, sources)` or the user presses "share with team".
  [§8.6](../spec/08-memory-and-knowledge.md#86-single-steward-and-proposals) defines the sole
  reviewer, consent, conflicts, expiry and transaction boundary. The adapter is not a participant
  in the Hub transaction.
- **Team skills:** a personal skill is proposed to the team through the skills
  hub (registry model of [ADR-0016](0016-registry-in-hub-postgres.md), section 1.3): immutable versions, label
  pointers (`default`, `canary`), evals as a gate, rollback by moving the
  pointer. Agents of the team receive the new digest on their next wake or
  through the hub watch stream while awake.
- **Organisation:** connectors sync wikis, glossaries and repositories into
  `o:<domain>` with source ACLs as tags (learned, "bronze"). An agent or person
  can propose a draft. Human publication follows the platform decision below.

### Conflicts and staleness

- Personal: isolated consolidation where supported; a user correction calls
  invalidate on the old memory, then retain. No silent overwrite of history.
- Team and organisation: no automatic supersession. A contradicting proposal is
  shown with the governed item it contradicts; the authorized reviewer supersedes it
  explicitly (`valid_until`, `superseded_by` on the hub record; the old
  indexed document is deleted, the record stays for audit).
- [§8.9](../spec/08-memory-and-knowledge.md#89-conflicts-staleness-and-supersession) owns
  staleness; personal facts have no automatic TTL. Recall caps, relevance and ranking follow
  [§8.7](../spec/08-memory-and-knowledge.md#87-recall-budget-and-ranking). Compaction neither
  grants retain permission nor deletes full results or audit records. Inseparable mixed input
  bypasses compression (§8.4.3).

### Privacy and security

- **Prompt injection:** a turn that read untrusted input (web, mail, external
  tickets, documents from outside the company) is tainted. A tainted turn requires explicit user consent
  to retain into the personal bank (provenance `taint=true`) but cannot propose
  to team or organisation memory without a visible "derived from untrusted
  input" mark on the steward's card; connectors never take instructions, only
  text. Publishing governed content requires a human decision.
- **Leaving a team:** membership comes from the IdP at login and from the
  hub; token lifetime follows [§5](../spec/05-identity-and-security.md). Existing tokens and
  handles never bypass checks at reuse. Team attribution is subject to erasure.
- **Losing access to a source:** every organisation snippet carries the ACL of
  its source document as tags; recall filters by the principal's groups on
  every call, so a person who loses access to a source stops seeing knowledge
  derived from it on the next read, including restore and export. Unknown ACLs deny access.
  Disable autonomous consolidation. The hub schedules isolated
  runs on one authorized ACL set at a time (chapter 8); absent enforceable
  isolation, skip consolidation. Tags alone do not enforce this boundary.
- **Erasure and export:** [§§8.10–11](../spec/08-memory-and-knowledge.md#810-forget-deletion-and-erasure)
  cover personal and caller-private state, derivatives and backups. One request starts a durable
  workflow, not a distributed transaction. No steward may waive erasure.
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
| (a) two tiers: learned snippets, governed pages | yes | agents propose drafts only; §8.12 owns the page state machine |
| (b) rights inherited from the source | yes, stricter | ACL tags from the source document, checked on every recall; Unity OSS checks only linked tables and shows a snippet without table links to everyone |
| (c) provenance; governed above learned | yes | provenance on every record; ranking rule above |
| (d) MCP contract for any agent | yes | [Knowledge v1 operation registry](../spec/08-memory-and-knowledge.md#knowledge-v1-operation-registry) is the sole HTTP/MCP map, including persisted feedback and human-only operations |
| (e) stewardship by domain | v1 | required before publication; cited-knowledge metrics and gap queue only in v1.1 |
| (f) knowledge as code | yes | private Git bodies; merge requests propose changes only |
| (g) RDF / OWL / OKF | later | Turtle export of pages; OKF only when the format is published |
| sync fail-safe | yes | cumulative domain inventory guard (§8.12) |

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

Decider in the spike: 50 synthetic recall questions before data admission (real sessions only
under the applicable pilot gate), precision@5 and p95 latency of merged recall. Compare Hindsight with an external
baseline; target at least 15 % better precision within the latency SLO (threshold proposed by external review; an assumption to
revisit after the spike).

### Operations

Each adapter needs a verified backup and restore procedure. The following
storage, upgrade and cost details describe the Hindsight deployment.

- Backup: the Hindsight database is part of the platform PostgreSQL backup,
  verified by isolated restore. After PITR keep Hindsight and all projections fenced until
  [§13.6.6](../spec/13-operations-and-recovery.md#1366-deny-journal-and-protected-head) replay,
  live reauthorization and deletion reconciliation pass. Test a pre-forget backup and a missing
  deny head: neither may serve forgotten bytes. Workspace restores use only the filtered view.
- Upgrades: use Hindsight's own migrations separately, subject to the shared rollback compatibility
  gate (§§12–13); incompatible rollback requires fenced recovery. Re-embed into a new bank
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
  tables; test interruption and resumption at each store (§8.14).

## Platform knowledge decision — §8.12

All clients use one Hub knowledge contract. PostgreSQL owns versioned ontology, facts,
ACLs and publication pointers; Git owns immutable page bodies, not grants or direct activation.
Imports including merged changes are proposals. Search and graph accelerators are discardable.
No extra graph service in v1, shared personal memory, or new memory engine. The §8.12 impact
and revocation tests are required even when the memory adapter changes.
