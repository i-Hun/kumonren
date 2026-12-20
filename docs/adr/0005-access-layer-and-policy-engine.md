# ADR-0005: Access layer and policy engine

Status: proposed (December 2026)
Amended 20 December 2026: SCIM and Cedar are part of the open source project, not an enterprise edition ([ADR-0021](0021-fully-open-source.md)); memory banks are resources of the `Authorizer` ([ADR-0020](0020-memory-layer.md)).

## Context
Agents act for people. The rule to enforce: user X lets agent A call tool T of
server S on resources of team Y, possibly with approval.

## Decision
- Authentication: direct OIDC to the customer IdP; identity key `(iss, sub)`;
  bundled Keycloak optional; SCIM later.
- Delegation: OAuth authorization-code per tool for personal tools, team
  credentials for team tools, both stored only in the MCP hub vault; explicit
  offline grant for background jobs; Hub JWTs per [§5.4.4](../spec/05-identity-and-security.md#544-authority-lifetimes),
  verified locally by
  gateways. Local verification does not replace current authorization, scope and
  epoch checks before dispatch (ADRs 0026 and 0034).
- Authorization v1: own RBAC and delegation tables in PostgreSQL behind an
  `Authorizer` interface. Later Cedar may implement that interface in the Hub,
  not a competing decision in gateways. Require live source checks even on cached hits.
  Role and action maps: [§5](../spec/05-identity-and-security.md), including scoped
  proposal reviewers and distinct domain owners and stewards. Remove reviewer rights
  while a JWT is valid: no approval or protected read.

## Rejected
- Agent holding raw user credentials.
- RFC 8693 token exchange as the v1 mechanism: few downstream APIs support it;
  kept for later where they do.
- OPA/Rego: does not embed into BEAM (sidecar or Wasm); app-level type
  checking needs JSON schemas maintained next to Rego, while Cedar has
  entities, actions and schema validation built in.
- OpenFGA/SpiceDB: a separate graph service is unjustified at ~30 teams and
  handles per-call delegation poorly.

## Would change it
Customers with central OPA mandates, or deep sharing hierarchies.
