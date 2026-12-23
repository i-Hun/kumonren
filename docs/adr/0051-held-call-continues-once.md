# ADR-0051: A held call continues once, an unknown one is never sent again

Status: proposed 2026-12-23. If accepted, it amends [ADR-0014](0014-kumoren-engine.md) and [ADR-0026](0026-hub-leadership-sessions-epoch.md). Needed by [#57](https://github.com/i-Hun/kumoren/issues/57).

## Context
[ADR-0014](0014-kumoren-engine.md#loop-amended-2026-12-22) settles a crash: a call that started and has no result is not run again. A call held for a person did nothing and runs when the turn continues. The code does both. Open before the first tool asks a person:

- ADR-0026 still allows up to three sends after an unknown outcome. ADR-0014, [ADR-0047](0047-where-we-must-be-better.md) and #57 allow no automatic repeat.
- No decision gives the order of the start mark, the use of the yes and the send.
- A turn has no waiting state. It would stay running, and after each lease an engine would take it and ask again.

This covers calls that go through the hub. Sandbox commands keep the rule of ADR-0014.

## Decision
1. **Waiting is a state of the turn.** The engine reports the wait under its claim. The hub stores the deadline, ends the claim and gives the turn to nobody. The turn stays the active one of its session, so later messages wait.
2. **One question per call.** The id of the approval request is a digest of the turn and the call. Asking again finds the same request and never moves the deadline.
3. **An answer makes the turn claimable**, in the transaction that stores the answer. A deadline needs no job: a claim also takes a waiting turn past its deadline. Stop ends a waiting turn at once.
4. **The order is fixed.** The engine writes the start mark. The hub checks rights and budget again. One transaction uses the yes and writes a send record, unique for the turn and the call. Only then the gateway sends, once. The result goes into the record.
5. **A started call is looked up, not guessed.** An engine that continues a turn asks the hub for the record:

| Record | What happens |
|---|---|
| With a result | The model gets the result |
| Without a result | The outcome is unknown. Nothing is sent |
| None | Nothing was sent. Step 4 goes on after its mark |

6. **Unknown is final for this yes.** The model is told. To try again it makes a new call with a new card, which says that the first outcome is unknown. A class of idempotency gives no automatic repeat. This would replace the three sends of ADR-0026.
7. **A no is a result.** A denial, a passed deadline, a lost right or an empty budget goes to the model as the result of the call, and nothing is sent.

## Alternatives
- **Repeat by class of idempotency, up to three sends (ADR-0026).** Finishes more calls without a person, but one wrong label of a server sends twice.
- **Call every started call unknown, without a record.** Less code. An engine that dies during a call loses a result the hub has, and a person is asked again about an action that worked.
- **Keep the process alive until the answer.** No new state. A restart loses the wait, and each open question holds an engine.
- **Run the turn again from its message.** Finished effects repeat, and the model is paid twice.

## Consequences
- One yes gives at most one send. The price is a rare second question: when the hub dies between the record and the send, nothing was sent, but nobody can prove it.
- A question that nobody answers blocks its session until the deadline or Stop.
- `approvals.use_once` and `approvals.decide` open their own transactions, and `pog` has no savepoints ([ADR-0043](0043-job-queue-in-postgres.md)). Both need an entry for an open transaction, as `audit.record` has.
- Asking the receiver whether a call arrived may come later. It only reads and never sends.

## Checks
On a synthetic MCP receiver that counts sends:

| Failure | Sends |
|---|---|
| Engine killed while the turn waits | 0 before the yes, 1 after it, one card |
| Engine killed between the start mark and the record | 1 |
| Hub killed between the record and the send | 0, outcome unknown |
| Reply of the receiver lost | 1, outcome unknown |
| The same call sent to the hub 20 times at once | 1 |
| Answer after the deadline, or right removed during the wait | 0 |
