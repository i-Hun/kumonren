# ADR-0005: Access layer and policy engine

Status: proposed (December 2026)

## Context
Agents act for people. The rule to enforce: user X lets agent A call tool T of
server S on resources of team Y, possibly with approval.

## Decision
- Authentication: direct OIDC to the customer IdP; identity key `(iss, sub)`;
  bundled Keycloak optional; SCIM in EE.
- Delegation: OAuth authorization-code per tool for personal tools, team
  credentials for team tools, both stored only in the MCP hub vault; explicit
  offline grant for background jobs; per-turn JWT (1–5 min) minted by the hub
  with agent subject, user actor, team ids and scopes, verified locally by
  gateways.
- Authorization v1: own RBAC and delegation tables in PostgreSQL behind an
  `Authorizer` interface. EE: Cedar policies (port process next to the hub,
  not a NIF; native library in gateways) behind the same interface.
- Roles: platform admin, security auditor, team admin, member, audited
  break-glass.

## Rejected
- Agent holding raw user credentials.
- RFC 8693 token exchange as the v1 mechanism: few downstream APIs support it;
  kept for EE where they do.
- OPA/Rego: does not embed into BEAM (sidecar or Wasm); app-level type
  checking needs JSON schemas maintained next to Rego, while Cedar has
  entities, actions and schema validation built in.
- OpenFGA/SpiceDB: a separate graph service is unjustified at ~30 teams and
  handles per-call delegation poorly.

## Would change it
Customers with central OPA mandates, or deep sharing hierarchies.
