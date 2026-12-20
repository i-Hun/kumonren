# ADR-0006: MCP hub: agentgateway plus our catalog and vault

Status: proposed (December 2026)

## Context
Hundreds of tools, most unused and many destructive; full schemas in search
results consumed most of the tool context; credentials for tools were moved
between places several times.

## Decision
- Data plane: agentgateway (Rust, Apache-2.0) for MCP protocol, OAuth
  validation, per-tool policy and telemetry.
- Our code: catalog, **credential vault as the only home of tool credentials**,
  curated tool profiles, `search → describe → call` with compact search hits,
  destructive tools hidden by default, approval gates, usage statistics.
- OAuth 2.1 authorization server with dynamic client registration for external
  MCP clients.

## Rejected
- Own MCP protocol proxy: the spec moves fast.
- Gateways tied to one cloud or designed for desktop Docker.
- Loading all tool schemas into the prompt.
