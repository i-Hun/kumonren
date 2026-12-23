# ADR-0054: Rights come from a role in a scope

Status: accepted 2026-12-23. Narrows the authorization part of [ADR-0005](0005-access-layer-and-policy-engine.md) to what [#56](https://github.com/i-Hun/kumoren/issues/56) needs.

## Context
The registry, the skills and the approvals ask the caller what a person may do and check no rights themselves. ADR-0005 lists about sixty actions and six roles for a company of a thousand. The pilot has ten people.

## Decision
1. **A right is a role in a scope.** A scope owns records, as in [ADR-0016](0016-registry-in-hub-postgres.md): `personal/<person>`, `team/<name>` or `company`. Anything not in the table is refused.

| Step | Own scope | Team lead | Team member | Everyone, in `company` |
|---|---|---|---|---|
| Use what is published | yes | yes | yes | yes |
| Drafts, history, propose a change | yes | yes | yes | no |
| Publish, reject, move a label, share, decide on a proposal | yes | yes | no | no |
| Change the roles | nobody | yes | no | no |

2. **An administrator is the lead of `company`.** They create teams and may change the roles in every team, so a team whose lead has left is not lost. They do not see into a team. They can give themselves a role there, and the record shows it.
3. **A hidden scope looks absent.** Whoever may not use a scope gets the same answer as for one that does not exist. "Refused" is only for people who belong to it.
4. **Every step asks the database.** Nothing is cached and no token carries a role, so a role that was taken away is gone for the next step. A step that already began is finished. A change of roles checks the right of its author under the lock of the change.
5. **The last change decides.** Changes are only added, so the table is also the record of who gave what to whom. The last administrator cannot be removed by a request.
6. **The first administrator is named by the installation**, not by a request: the local user on one computer. How a company names its own comes with [#55](https://github.com/i-Hun/kumoren/issues/55).

`packages/rights` answers two questions: in which scopes may this person do this, and may they do it here. The first answer is the `scopes` that the registry and the skills take.

## Who asks what

| Issue | Question |
|---|---|
| [#57](https://github.com/i-Hun/kumoren/issues/57) | Does the person who asked still have the right, after the wait? |
| [#61](https://github.com/i-Hun/kumoren/issues/61) | May this person use the server of this tool? |
| [#63](https://github.com/i-Hun/kumoren/issues/63) | Whose skills do they see, edit, publish and share? |
| [#64](https://github.com/i-Hun/kumoren/issues/64) | Does the person who asked belong to the team of the agent? |

## Ready packages
Compared by their source on 23 December 2026; none was run.

- **`howdy_auth`** is the only one of about 1,800 Gleam packages on Hex with roles in scopes. Its roles need its own table of users, its sign-in and its web framework.
- **`casbin`** (Elixir) keeps the rules in the memory of each process. A change in the database is unseen until a reload, against rule 4.
- **`licet`** (Elixir) checks relations as SpiceDB does. One release, 0.1.0. It writes through Ecto, so a change cannot share a transaction with our `pog`, and by default a check reads a snapshot some seconds old.

What is left for us is one `case` that the compiler checks for gaps, and two tables. If nested teams make them too small, look at `licet` again.

## Alternatives
- **Roles in the token of a session.** No read per step. A role that was taken away would work until the token expires.
- **Actions per person.** Fits every wish, and nobody can say who may publish.
- **Only members and an administrator.** One role less, but each publication and each new member waits for the administrator.

## Consequences
- One role covers all skills, tools and agents of a team. A right to a single tool needs a new decision.
- A role is not enough: the caller also asks sign-in whether the person is active. So a turn that outlives the last sign-in by ten hours gets no further right. After a wait for an approval the person has just answered, so they are active.
- Whoever is disabled loses their roles in the same transaction ([ADR-0022](0022-background-start-check-and-revocation.md)). This comes with #55.
- Refused steps are not recorded yet: [#58](https://github.com/i-Hun/kumoren/issues/58).
