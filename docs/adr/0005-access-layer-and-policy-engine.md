# ADR-0005: Access layer and policy engine

Status: proposed 2026-12; amended 2026-12-20.

## Context
User X lets agent A call tool T on team Y's resources, possibly with approval.

## Decision
- Direct OIDC to the customer IdP; identity `(iss, sub)`; Keycloak optional; SCIM and Cedar open source ([ADR-0021](0021-fully-open-source.md)).
- Tool credentials (personal OAuth, team) only in the hub vault; offline grants for background jobs; hub JWTs ([§5.4.4](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/05-identity-and-security.md#544-authority-lifetimes)) never replace current checks before dispatch.
- v1 authorization: own RBAC and delegation tables behind `Authorizer` (memory banks included); Cedar may later implement it in the hub, never in gateways. Roles: [§5](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/05-identity-and-security.md).
- No raw credentials in agents, RFC 8693 in v1, OPA or OpenFGA/SpiceDB.

## Consequences
- Revisit for central OPA mandates or deep sharing hierarchies.
