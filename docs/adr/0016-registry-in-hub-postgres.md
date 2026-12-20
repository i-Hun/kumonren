# ADR-0016: Registry of skills, MCP servers and agent profiles in the hub's PostgreSQL, modelled on Nacos

Status: proposed (20 December 2026). Comparison: [references.md, section 2](../references.md#2-agent-platforms-registries-and-building-blocks).

## Context
The project owner asked whether Kumoren needs a registry layer like Nacos
(service registry, dynamic configuration and, since 3.x, an AI registry for MCP
servers, agents, skills, prompts and agent specs). Nacos 3.3.1 (Apache-2.0,
Java 17) models AI resources as `namespace + type + name`, immutable published
versions, mutable labels (`latest`, others) that never point at drafts, a
draft → review → publish lifecycle, an optimistic-lock metadata version, and
`AgentSpec` as a composite package resolved by version or label
([resource model](https://github.com/alibaba/nacos/blob/develop/specs/en/ai/ai-resource-model-spec.md),
[agent spec](https://github.com/alibaba/nacos/blob/develop/specs/en/ai/agentspec-spec.md)).
Its own skill spec says clients poll skills with an ETag every 10 s; skills are
not pushed.

## Decision
- The registry is a hub module over PostgreSQL: `resource(scope, type, name,
  owner, lifecycle)`, `resource_version(…, version, digest, status, payload)`,
  `resource_label(resource, label) → version`. Types: `skill`, `mcp_server`,
  `tool_profile`, `agent_profile`, `model_policy`, `knowledge_domain`.
  Published versions are immutable; labels (`default`, `canary`, a team pin)
  move; every label move is an audit event and the rollback path.
- For `knowledge_domain`, registry entries reference §8 domain IDs only; labels cannot
  publish or roll back schema, facts or rights. §8 governs their scopes and migrations.
  For skills, scope follows the skills levels: platform → team → personal (section 1.3).
  The `Authorizer` filters inside the query, not after it.
- An agent profile resolves on the server into one content-addressed bundle
  (skill digests, MCP profile, model policy). A pod fetches it on wake with
  `If-None-Match`; while awake it holds the hub stream and gets a
  `bundle_changed` hint, then refetches. Sleeping pods need nothing pushed.
  Changes that need an engine restart are applied when the agent is idle
  (Dictator's `restartWhenIdle`).
- `server.json` of the MCP Registry is the import/export format for MCP
  server records; Backstage-style `owner` and `lifecycle` fields on every record.

## Rejected
- Running Nacos: a second stateful JVM cluster (JRaft + Distro) with its own
  users and permissions next to the hub; in OIDC mode non-admin authorization
  must call an external endpoint we would write anyway; Java-first clients.
- Consul: BSL 1.1 since 1.17, fails the licence rule (ADR-0021).
- etcd: a key-value primitive; the model would be rebuilt on top.
- Kubernetes CRDs as the source of truth: ties user-level permissions to
  cluster RBAC and needs cluster-admin approval (ADR-0011).
- agentregistry (v0.5.0) and IBM ContextForge: a second catalog; ContextForge
  overlaps agentgateway.

## Consequences
- About three tables and a resolver; no new stateful system.
- The registry, the skills hub (1.3) and the MCP catalog (1.4) are one
  module with one versioning rule.
