# ADR-0006: MCP hub: agentgateway plus our catalog and vault

Status: proposed 2026-12; amended 2026-12-20.

## Context
Hundreds of tools, many destructive; full schemas flood the context.

## Decision
- agentgateway (Apache-2.0) handles MCP transports, checks hub JWTs, enforces hub decisions; no own policy ([§9.9](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/09-registry-skills-mcp.md#99-mcp-call-authorization-through-agentgateway)).
- Ours: catalog (in the [registry](0016-registry-in-hub-postgres.md)), vault as the only home of tool credentials, tool profiles, `search → describe → call`, destructive tools hidden by default, approvals.
- Revoked grant or unreachable hub: no discovery, materialization or send.
- External MCP clients: static IdP client or PAT in v1; no DCR.
- Bounded previews to the model; a retry never revives consumed consent ([ADR-0034](0034-approval-card-and-scopes.md)).

## Consequences
- A second process with per-release config; revisit when Gleam MCP libraries mature.
