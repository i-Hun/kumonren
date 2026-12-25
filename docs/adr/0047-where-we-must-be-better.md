# ADR-0047: Where Kumonren must be better, and how we avoid building too much

Status: accepted 2026-12-22.

## Context
[Omnara](https://github.com/omnara-ai/omnara) is the closest working product: an open agent platform in Go with PostgreSQL. The owner wants to be ahead of it and of the others in [References](../REFERENCES.md). "Better" needs a test; some design may be unnecessary.

Facts about Omnara are from its documentation at commit [`b125b530`](https://github.com/omnara-ai/omnara/tree/b125b530/docs), read on 22 December 2026.

## Decision

### Not worse than Omnara
We take the ideas of its recovery, not the code:

- A turn is held by a lease that is renewed. A holder that lost it can write nothing.
- A step is saved in one transaction with its event.
- A tool call with an unknown outcome is not repeated. The model is told so.
- A planned restart lets the current step finish, then hands the turn over.

### Better, and how we prove it

| # | Omnara | Kumonren | Test | Issue |
|---|---|---|---|---|
| 1 | Checks the budget before a call, but running calls may exceed it, one per agent | The maximum price is reserved first, so parallel calls cannot exceed the limit together | Ten parallel calls, money for three, replies held: three are sent | [#50](https://github.com/i-Hun/kumonren/issues/50), [#59](https://github.com/i-Hun/kumonren/issues/59) |
| 2 | A model call cut off by a crash is retried; the provider may bill both | The first call stays counted at its maximum until reconciled; a retry needs its own reservation | Kill the hub between sending and settling: the first reservation stays, a retry has its own | [#50](https://github.com/i-Hun/kumonren/issues/50) |
| 3 | An approval waits without a deadline | No answer in time is a refusal. After the wait, rights and budget are checked again | Approve after the deadline, or after the right was removed: no action | [#57](https://github.com/i-Hun/kumonren/issues/57) |
| 4 | A subagent may start from another profile, with its tools, except integrations | Rights are the intersection of person, parent and target ([ADR-0023](0023-synchronous-delegation-v1.md)) | A worker with a wider profile is refused what the person may not do | [#69](https://github.com/i-Hun/kumonren/issues/69) |
| 5 | Secrets can be given to a machine as environment values | A sandbox has no keys and no network | From the sandbox: no key in the environment, no connection | [#47](https://github.com/i-Hun/kumonren/issues/47) |
| 6 | We found no filter of personal fields before the model | A tool gives the model only the fields its schema allows | A forbidden field is absent from the request to the provider | [#62](https://github.com/i-Hun/kumonren/issues/62) |
| 7 | Backups are left to the operator | CI restores a copy; old tokens and approvals stop working | Restore, then use an old token and an old approval: both refused | [#72](https://github.com/i-Hun/kumonren/issues/72) |
| 8 | After a crash another worker continues, usually in 60 to 90 seconds | Target: at most 30 seconds | Kill the engine, measure the time to the next step | [#312](https://github.com/i-Hun/kumonren/issues/312) |

A row is a claim only when its test is in CI. Until then we say "planned".

In `apps/hub/test/hub`: row 1 is `spend_limits_test`; row 3 is `send_test` and `mcp/late_yes_test`.

### Against building too much
1. **First a user, then a part.** A port, table, setting or package enters with the code that calls it, in the same pull request; the first slice of a package counts. A second adapter waits for a real need.
2. **A proposed decision is not a requirement.** Nobody builds from it. The first code that needs it asks the owner to accept it.
3. **A stage closes with a clean-up.** A decision of that stage which no code used is withdrawn or moved to "Later" in the [roadmap](../ROADMAP.md).
4. **The riskiest assumption first.** A stage begins with the check that could cancel its design, as with the job queue.
5. **Ready part or own code** is decided again when our version needs a second round of repairs for the same failure.

## Alternatives
- **Build on Omnara.** Faster start, but rows 1 to 4 change its core: a permanent fork in a second language.
- **Compare lists of features.** Shows nothing about failures.
- **Freeze the design until the pilot.** Also stops the corrections that code brings.

## Consequences
- Each issue above takes the test of its row into its acceptance.
- Omnara moves on. Read the table again after each stage.
