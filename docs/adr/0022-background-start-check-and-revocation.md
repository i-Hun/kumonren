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
- A person is waiting, admitted or shut out. With `KUMOREN_ADMISSION=approval` newcomers except the [first administrator](0054-rights-of-a-person.md) wait without a session or permission to work. The hub redirects them to `/app/?signin=waiting` to sign in again after approval. Changing the setting shuts nobody out.
- Every request reads the session. The first one after 15 minutes refreshes at the provider, the others wait for it.
- `invalid_grant` and similar answers end the session, and so does an answer that fails a check. No answer means no access, and the session stays for later. It ends then only if the answer was lost after the provider had replaced the refresh token.
- A person without another live session then also loses the right to work without a browser, until they sign in again or the provider confirms their background grant. Without a refusal the word of the provider holds for ten hours.
- A session lives 15 minutes if the provider gives no refresh token or answers a refresh without an ID token.
- Not built: groups, sign-out at the provider, and a page where an administrator admits people or shuts them out: the API and the commands `enable` and `disable` do both.

## Work without a browser (built 2026-12-24)
- The adapter is `oidc_refresh`. The hub keeps one refresh token per person, the background grant, apart from those of the browsers: providers replace a token at each use, so a shared one would sign the other holder out.
- When a surface works without a browser, a sign-in is followed by a second, silent authorization (`prompt=none`), with `offline_access` if the provider lists it. If it fails, the person is still signed in. The link on `/app/background` is their own choice, so that request is not silent: a provider that needs consent for `offline_access` can ask for it there.
- The grant is sealed with `KUMOREN_GRANT_SECRET` for its person. A new secret loses all grants, a restore and `disable` too.
- A word of the provider younger than 300 s is enough. Otherwise one caller asks; a start that comes meanwhile is tried again in a moment. After silence nobody asks about this person for a minute, or about anybody for 10 s.
- New work needs a clear yes and waits for a silent provider up to 6 h, counted from the start of the silence or from the work, whichever is later. A failure of our database is no silence: the hub tries again. Without a grant a word from the last 15 minutes is a yes: a browser is open.
- Open work asks at its steps. Silence does not stop it while the last word is younger than ten hours; a refusal does.
- A refusal deletes the grant it was about, with every older word, and makes each open browser ask at its next request. One that comes late does not touch a newer grant or sign-in. A disabled account and a grant lost at the provider look the same, so the person is told to sign in once, not that they were shut out.
- On `/app/background` a person withdraws the grant. That deletes the copy of the hub, not the consent at the provider, and no sign-in brings it back until they allow it.
- Not built: the postflight probe, the other adapters and the epochs. Only Mattermost starts work without a browser today.

## Consequences
- IdP outages delay background work; re-enabling restores no grants.
