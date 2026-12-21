# ADR-0006: MCP hub: agentgateway plus our catalog and vault

Status: proposed (December 2026); amended 20 December 2026.

## Context
Hundreds of tools, many destructive; full schemas flood the context; tool credentials kept moving.

## Decision
- agentgateway (Apache-2.0) handles MCP transports, checks hub JWTs and enforces hub decisions; it has no policy of its own ([§9.9](../spec/09-registry-skills-mcp.md#99-mcp-call-authorization-through-agentgateway)).
- Ours: catalog (in the [registry](0016-registry-in-hub-postgres.md)), the vault as the only home of tool credentials, tool profiles, `search → describe → call`, destructive tools hidden by default, approvals.
- Revoked grant or unreachable hub: no discovery, materialization or send.
- External MCP clients: static IdP client or PAT in v1; no DCR.
- Bounded previews to the model; a retry never revives consumed consent ([ADR-0034](0034-approval-card-and-scopes.md)).

## Consequences
- A second process whose config changes per release; revisit when Gleam MCP libraries mature.
