# ADR-0006: MCP hub: agentgateway plus our catalog and vault

Status: proposed (December 2026); assessment added 20 December 2026
Amended 20 December 2026: the hub uses Gleam ([ADR-0018](0018-hub-and-ui-elixir-liveview.md)); v1 uses a static IdP client or PAT instead of dynamic client registration and truncates tool output ([ADR-0019](0019-review-items-and-v1-guards.md)); the catalog is part of the registry ([ADR-0016](0016-registry-in-hub-postgres.md)).

## Context
Hundreds of tools, most unused and many destructive; full schemas in search
results consumed most of the tool context; credentials for tools were moved
between places several times.

## Decision
- Data plane: agentgateway (Rust, Apache-2.0) handles MCP, checks Hub JWTs,
  enforces claims and mandatory online Hub decisions, and emits telemetry.
  The Hub owns OAuth exchange, classification and policy ([§9.9](../spec/09-registry-skills-mcp.md#99-mcp-call-authorization-through-agentgateway)).
- Our code: catalog, **credential vault as the only home of tool credentials**,
  curated tool profiles, `search → describe → call` with compact search hits,
  destructive tools hidden by default, approval gates, usage statistics.
- External MCP clients use a static IdP client or a hub PAT in v1; defer dynamic
  client registration. Return bounded previews to the model and retain full tool
  results separately under live ACLs. A retry never revives consumed consent
  (ADR-0034).

## Rejected
- Own MCP protocol proxy: the spec moves fast.
- Gateways tied to one cloud or designed for desktop Docker.
- Loading all tool schemas into the prompt.

## Assessment: agentgateway versus a gateway of our own (December 2026)
Facts: agentgateway is a Linux Foundation project in Rust, Apache-2.0, minor
releases about monthly (v1.5.0 27 Aug, v1.6.0 2 Oct, v1.7.0 27 Oct, v1.8.1
1 Dec 2026). It handles MCP transports, federation of many upstream servers,
JWT/OAuth validation, per-tool authorization on claims and OpenTelemetry. It
has no per-user credential vault, no curated catalog and no approval flow;
those stay ours in any variant.

| Variant | Our code | Hops | Risk |
|---|---|---|---|
| agentgateway + our vault/catalog (chosen) | catalog, vault, `search/describe/call`, approvals, token minting | agent → agentgateway → MCP server | config/behaviour changes per minor release; second process to operate |
| MCP gateway fully in Gleam | the above plus protocol, transports, OAuth to upstream servers | one | MCP spec churn lands on us; Gleam `mcp_client` is 0.1.0 |
| Reuse an earlier in-house gateway | none new | one | another language in the stack; protocol work stays ours |

Why it stays: the protocol surface (transports, spec revisions, federation) is
the part that churns, and agentgateway absorbs it. To avoid a policy
"split-brain", all decisions are made by the hub: the turn token carries the
allowed tool set and grant ids as ceilings. Test an allowed claim followed by
revocation or an unreachable Hub: no discovery, materialization or send.

Would change it: agentgateway configuration churn costing more than our own
protocol layer, or Gleam MCP libraries reaching 1.0 with streamable HTTP and
OAuth client support → move the data plane into the hub.
