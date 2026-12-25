# ADR-0091: A company directory manages people and team roles

Status: proposed 2026-12-25, together with its code. Issue [#307](https://github.com/i-Hun/kumonren/issues/307). Builds on [ADR-0054](0054-rights-of-a-person.md) and [ADR-0081](0081-one-provider-and-what-it-is-asked.md).

## Context
Whoever leaves the company keeps access until somebody shuts them out by hand. API keys and roles stay. Company directories send such changes with SCIM 2.0 ([RFC 7643](https://www.rfc-editor.org/rfc/rfc7643), [RFC 7644](https://www.rfc-editor.org/rfc/rfc7644)).

## Decision
- The hub serves `/scim/v2` (Users, Groups) only when `KUMONREN_SCIM_TOKEN` is set. The token is the directory's own key, 32 characters or more, and nothing else. It needs company sign-in.
- `packages/directory` keeps the copy. The hub applies it in the same transaction: `people`, keys and `rights`.
- **A person** is linked to their sign-in by `externalId` (else `userName`) and the claim `KUMONREN_SCIM_CLAIM`, `sub` by default. They are let in without approval, also before the first sign-in.
- **Deactivated or removed:** sessions, the background grant, API keys, keys at MCP servers and roles end at once. Keys of teams that they made stay, as with `disable`.
- **Back again:** the directory lets in only whom it shut out itself. What an administrator decided stands. Ended keys stay ended.
- **Groups** give roles by `KUMONREN_SCIM_GROUPS`, such as `Platform=team/platform:member;Admins=company:lead`. A named team is made when it is missing. The higher of two roles counts. The directory takes away only roles that it gave.
- **The last administrator** keeps the role, also when deactivated (without access). The operator can `enable` them, or `disable` them and name another.
- Every step reads what the copy says now and writes only the difference, one change at a time. A repeat or a late call changes nothing that a later one said.

## Settings by directory
None is tried against a real directory.

| Directory | Settings |
|---|---|
| Okta | none: `externalId` is the Okta user id, which is `sub` |
| Microsoft Entra ID | map `externalId` to `objectId`, set `KUMONREN_SCIM_CLAIM=oid` |

With a claim other than `sub` a person is linked when the provider next vouches for them. Until then the directory cannot shut them out here. Their access still ends when the provider refuses them or has not vouched for ten hours. Choose a claim that people cannot change.

## Protocol
Filters are `attribute eq "value"` on `userName`, `displayName`, `externalId` and `id`. `PATCH` takes add, replace and remove. There is no bulk, sorting, ETag, `/Schemas` or `/ResourceTypes`. Attributes that the hub does not use are ignored.

## Alternatives
- **Groups from the ID token.** They change only at a sign-in, and nobody signs in who has left.
- **An adapter for each directory API.** SCIM is what they all send.
- **Mapping groups in the web UI.** More to build; the operator already holds the settings.

## Consequences
- The hub must be reachable from the directory.
- After a restore from a backup, start a full synchronisation in the directory: the copy is as old as the backup.
- A change of the mapping takes effect for a person at the next change that the directory sends about them or their mapped groups.
