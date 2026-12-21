# ADR-0016: Registry of skills, MCP servers and agent profiles in the hub's PostgreSQL, modelled on Nacos

Status: proposed 2026-12-20. Comparison: [references.md](../references.md).

## Context
Skills, MCP servers and profiles need versioned, labelled, owned records without a second stateful cluster.

## Decision
- Hub module over PostgreSQL: `resource`, `resource_version`, `resource_label`, keyed by `namespace + type + name`. Types: `skill`, `mcp_server`, `tool_profile`, `agent_profile`, `model_policy`, `knowledge_domain` (references only [§8](../spec/08-memory-and-knowledge.md) domain IDs).
- Versions immutable; labels move, audited; moving a label is rollback. `Authorizer` filters inside the query.
- A profile resolves to one bundle; pods fetch on wake and on `bundle_changed`; restart-requiring changes apply when the agent is idle.
- Import/export: MCP Registry `server.json`; every record has `owner` and `lifecycle`.
- No Nacos, Consul, etcd or CRDs.

## Consequences
- About three tables and a resolver.
