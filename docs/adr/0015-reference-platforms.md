# ADR-0015: Architecture template: Coder and JupyterHub for agents, GitLab Runner for jobs, Databricks for the plane split

Status: proposed (20 December 2026). Comparison: [references.md](../references.md).

## Context
The project owner asked to take the architecture of mature self-hosted
platforms that companies run for a thousand people, with a usage model and an
access model, and carry it over to agents. Six were read in detail (JupyterHub,
Coder, GitLab, Backstage, Databricks, Telegram Dictator).

## Decision
- **Agent lifecycle from Coder and JupyterHub:** a thin control plane that owns
  all state in PostgreSQL; one isolated place per user created from a
  versioned template; stop on idle, start on demand; a spawner/driver interface
  so the same control plane runs on Kubernetes and on one machine.
- **Jobs from GitLab Runner:** pull model (later), executors by labels, credentials
  living only for the job.
- **Plane split and identity from Databricks:** control plane separate from
  compute plane, compute dials out (no inbound ports), identity at the
  installation level with teams as assignment units, service principals for
  team agents, compute policies with required cost tags, usage as queryable
  tables, one grant model for every asset including context. Both planes run at
  the customer; nothing is vendor-hosted.
- **Catalog shape from Backstage:** every registry record has an owner and a
  lifecycle; content can live in git.
- **Agent wrapping from Dictator:** keys outside the agent, one tool catalog
  generating the agent's MCP configuration, `deny < confirm < allow`,
  approvals as events in the turn stream, restart only when idle.

Mapping: personal workspace → personal agent pod; group/team → team agent with
team credentials and budget; template → agent template; plugin → skill bundle
or MCP server; runner → compute executor; metastore → memory, knowledge and
registry shared by all teams.

## Rejected
- Coder as a component: AGPL core, groups/IdP sync/SCIM/audit in the paid tier,
  telemetry on by default, its agent feature capped at five concurrent agents
  without a paid licence and metered to the vendor; Terraform on every start is
  the wrong tool for a pod.
- JupyterHub as a component: single hub process that owns its database, roles
  in static configuration, no audit; activity defined by HTTP traffic.
- GitLab's group tree: inherited access cannot be lowered; flat teams instead.
- Backstage as the hub: a framework each customer assembles and builds; no
  runtime; permission UI only in commercial distributions.
- Databricks' business model (vendor control plane, serverless at the vendor,
  DBU billing): Kumoren is installed and run by the customer.

## Consequences
- Governance features that the references sell as paid (groups, IdP sync,
  SCIM, audit, organizations) are part of Kumoren under Apache-2.0 (ADR-0021).
- The agent analogy breaks in three places the references do not cover:
  agents act on behalf of users with delegated credentials, wake on events
  while the user is away, and cost tokens rather than CPU. These are handled by
  turn tokens (section 7), the hub scheduler and quotas at the model gateway.
