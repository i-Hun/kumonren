# ADR-0016: Registry of skills, MCP servers and agent profiles in the hub's PostgreSQL, modelled on Nacos

Status: accepted by the owner on 2026-12-23: versions, labels and profiles live in the PostgreSQL of the hub, without a separate registry service. Proposed 2026-12-20. Comparison: [references.md](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/references.md).

## Context
Skills, MCP servers and profiles need versioned, labelled, owned records without a second stateful cluster.

## Decision
- Hub module over PostgreSQL: `resource`, `resource_version`, `resource_label`, keyed by `scope + type + name`. Types: `skill`, `mcp_server`, `tool_profile`, `agent_profile`, `model_policy`, `knowledge_domain` (references only [§8](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md) domain IDs).
- Versions immutable; labels move, audited; moving a label is rollback. `Authorizer` filters inside the query.
- A profile resolves to one bundle; pods fetch on wake and on `bundle_changed`; restart-requiring changes apply when the agent is idle.
- Import/export: MCP Registry `server.json`; every record has `owner` and `lifecycle`.
- No Nacos, Consul, etcd or CRDs.

## Consequences
- About three tables and a resolver.
- `packages/registry` holds the three tables: versions with one draft and one version in review, labels whose moves are their own record, and reads limited to scopes. Every change also adds an entry to the action log of `packages/audit`, in the same transaction. It knows the three types that [#60](https://github.com/i-Hun/kumonren/issues/60) names. Other types, `lifecycle`, bundles and import come with the code that uses them.
- `scope` is the owner and never changes. Sharing with another scope is a grant beside the record, not a change of its scope. For skills `packages/skill_hub` keeps these grants.
- Whoever may use a record of another scope can propose a change from a scope where they write, a wish of the owner from 2026-12-23. A proposal is not a draft, so many may wait while one draft stands. It names the version it was made from, and when the owner takes it, it becomes the next draft. `packages/skill_hub` does this for skills; other kinds follow when somebody needs it.
