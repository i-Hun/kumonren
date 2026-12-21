# ADR-0005: Access layer and policy engine

Status: proposed (December 2026); amended 20 December 2026.

## Context
Agents act for people: user X lets agent A call tool T on team Y's resources, possibly with approval.

## Decision
- Direct OIDC to the customer IdP; identity `(iss, sub)`; Keycloak optional; SCIM and Cedar are open source ([ADR-0021](0021-fully-open-source.md)).
- Tool credentials (personal OAuth, team credentials) live only in the hub vault; offline grants for background jobs; hub JWTs per [§5.4.4](../spec/05-identity-and-security.md#544-authority-lifetimes) never replace current checks before dispatch.
- v1 authorization: own RBAC and delegation tables behind `Authorizer` (memory banks included); Cedar may later implement it in the hub, never in gateways. Roles: [§5](../spec/05-identity-and-security.md).
- Rejected: raw credentials in agents, RFC 8693 in v1, OPA, OpenFGA/SpiceDB.

## Consequences
- Revisit for central OPA mandates or deep sharing hierarchies.
