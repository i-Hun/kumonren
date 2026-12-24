# ADR-0022: Background start check and revocation

Status: accepted 2026-12-20. Closes review B01; amended after `5d6d9df`.

## Context
Agents run without a live user and SCIM is after v1, so a disabled person's agent could keep using offline grants.

## Decision
- Web sessions: OIDC refresh every 15 min, idle 30 min, absolute 10 h.
- `IdpStatus` adapter (`oidc_refresh`, `keycloak_admin`, `http_webhook`); cache ≤ 300 s, advisory.
- `BackgroundStart.check` before every background start, retry, continuation, delegated call and messenger wake: disabled → revoke; unreachable → defer ≤ `background.idpDeferMax` (6 h), then skip; never assume active.
- Postflight must detect a disabled test user, else `background.enabled=false`.
- Revocation is fenced and published under §13.6.6, then one epoch-checked transaction.
- A service agent has one human owner; on owner loss it is `orphaned`/`suspended`; grants never transfer.
- Rules: [§5](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/05-identity-and-security.md).

## Browser sessions (built 2026-12-23)
- `packages/people` keeps people by `(issuer, subject)` and the sessions of their browsers; `oidcc` speaks to the provider.
- A person is waiting, admitted or shut out. With `KUMOREN_ADMISSION=approval` a first sign-in leaves only a request, without a session or a right to work, until an administrator admits them. A later change of the setting shuts nobody out. Administrators admit people and shut them out on the page `/app/people`; the API and the commands `enable` and `disable` do both too.
- Every request reads the session. The first one after 15 minutes refreshes at the provider, the others wait for it.
- `invalid_grant` and similar answers end the session, and so does an answer that fails a check. No answer means no access, and the session stays for later. It ends then only if the answer was lost after the provider had replaced the refresh token.
- A person without another live session then also loses the right to work without a browser, until they sign in again. Without a refusal the word of the provider holds for ten hours.
- A session lives 15 minutes if the provider gives no refresh token or answers a refresh without an ID token.
- Not built: `IdpStatus` for background starts, groups, sign-out at the provider.

## Consequences
- IdP outages delay background work; re-enabling restores no grants.
