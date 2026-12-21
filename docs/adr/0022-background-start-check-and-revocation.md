# ADR-0022: Background start check and revocation

Status: accepted (20 December 2026). Closes review B01. Post-probe amendment to `5d6d9df`.

## Context
Agents run without a live user and SCIM is after v1, so a disabled person's agent could keep
using offline grants.

## Decision
- Web sessions: OIDC refresh every 15 min, idle 30 min, absolute 10 h.
- `IdpStatus` adapter (`oidc_refresh`, `keycloak_admin`, `http_webhook`); cache ≤ 300 s, advisory.
- `BackgroundStart.check` before every background start, retry, continuation, delegated call and
  messenger wake: disabled → revoke; unreachable → defer ≤ `background.idpDeferMax` (6 h), then
  skip, never assume active.
- Postflight must detect a disabled test user, else `background.enabled=false`.
- Revocation is fenced and published under §13.6.6, then one epoch-checked transaction.
- A service agent has one human owner and is `orphaned`/`suspended` on owner loss; grants never transfer.
- Rules: [chapter 5](../spec/05-identity-and-security.md).

## Consequences
- IdP outages delay background work; re-enabling restores no grants.
