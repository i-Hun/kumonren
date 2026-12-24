# ADR-0069: Scripts and services call the API with keys

Status: accepted 2026-12-24. Keeps [ADR-0022](0022-background-start-check-and-revocation.md) and [ADR-0054](0054-rights-of-a-person.md).

## Context
Scripts and services need `/api/v1` without a browser. The token of the local user is one secret of the installation: it cannot name its sender, end alone or be narrowed.

## Decision
1. **Keys of the hub.** A key is a random secret beginning with `kmk_`, shown once; the database keeps its SHA-256. It is sent as a bearer token, ends after 1 to 365 days and can be revoked at once. A dead key is not removed. Creation and revocation go to the action log.
2. **Owner and principal.** A person makes their own keys, and such a key acts as that person. An administrator makes the keys of a team: each acts as a principal of its own, `service-<key id>`, a member of that team. A person of a company needs a [background grant](0022-background-start-check-and-revocation.md#work-without-a-browser-built-2026-12-24) to make a key.
3. **A key only narrows.** `read` allows GET and HEAD only. No key manages keys or answers an approval card; a `write` key may answer a [question](0062-question-with-a-default.md), since the answer is text and permits nothing. A key of a team reaches only `/me`, `/turns` and its own `/teams/{team}`. Every route still checks the rights of the principal.
4. **The owner must be active.** Each request checks it, and anything but reading asks for a clear yes. An open event stream is checked again. A key of a team is active while the key works.
5. **Limits of an owner.** All keys of an owner share the requests of a fixed minute, counted in PostgreSQL for all copies of the hub (`KUMOREN_KEY_REQUESTS_PER_MINUTE`, 120). A request with a key may announce at most `KUMOREN_KEY_BODY_BYTES` (200000); a chunked one is refused.
6. **Money.** A key has no budget of its own. The installation, person and team limits act as for any conversation; a conversation of a team key counts for its principal and its team.
7. **Ending.** A user ends their own key, an administrator any key. Revoking a team key through the API also removes its principal from the team. `disable` of a person revokes their keys, and `restored` revokes every key, since one ended after the backup would work again.
8. **A waiting message ends with its key.** `sessions.message` keeps the id of the key that sent it; a repeat keeps the first sender. Such a message is never a correction of a running turn, it waits as the next one. A claim of its turn asks whether the key still works, until the journal has work of that turn: a reserved model request or a read document. If the key has ended, the turn fails with `key_not_active` and the next message goes on. Without an answer the claim gets 503.

## Alternatives
- **Tokens of the identity provider** (client credentials). One secret less, but an installation without a company has no provider, and each script would need a client registered there.
- **A key of a team that acts as its maker.** No new principal, but it would carry the rights of that person and stop when they leave.
- **Rights chosen for each key.** Finer, but a second set of rights to keep in step with roles.
- **Counting requests in the memory of the hub.** No writes, but every copy would allow the whole limit.
- **A budget for each key.** Tighter, but person and team limits already bound what keys spend.

## Consequences
- A leaked key works until it ends or somebody revokes it.
- Revoking a personal key does not stop turns that have begun: they are the person's. Conversations of a dead team key get no new claim, held call or sandbox operation.
- A script cannot correct a turn that runs.
- A team key that expired, or was ended by `restored`, stays listed as a member of its team.
- Every request with a working key writes to the database to be counted, also one that is then refused.
- Fixed minutes allow up to twice the limit around the turn of a minute.
- The token of the local user stays, without these limits.
