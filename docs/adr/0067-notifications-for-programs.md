# ADR-0067: Kumonren tells a program that a turn has ended or waits

Status: proposed 2026-12-24, together with its code. The owner asked for the function; this page says how it works. Builds on [ADR-0065](0065-keys-for-programs.md) and [ADR-0043](0043-job-queue-in-postgres.md).

## Context
A program that asks an agent with a key had to ask again and again whether the answer is there. When the agent waited for its person, nobody was told at all.

## Decision
1. **One address for each key.** The person of the key sets it on the page of the keys or with `PUT /api/v1/keys/{id}/notifications`, and switches it off there. For a key of a team an administrator does this, as with its limit. The program itself cannot. A revoked key has none.
2. **Four events**, only about conversations of this key: `turn.done`, `turn.failed`, `turn.stopped` and `turn.waiting`, when the agent has asked a person something.
3. **A notification holds ids and a state.** The program reads the text with its key. A wrong address learns nothing that anybody said.
4. **It is stored with the change.** The end of the turn, the notification and its job in the queue are one transaction, so a hub that dies loses none.
5. **It is tried for a day.** Any answer but a 2xx within five seconds counts as a failure, a redirect too. After a failure the address gets a pause that grows from five seconds to five minutes, so a program that is down does not hold up the others.
6. **What was missed can be read.** `GET` on the same path lists the notifications after a number, also for the program. Numbers have no gap, and none appears after a higher one. After 30 days [maintenance](0066-scheduled-maintenance.md) deletes them.
7. **Signatures follow [Standard Webhooks](https://www.standardwebhooks.com)**, for which most languages have a library. The secret is shown once. The hub makes it from `KUMONREN_WEBHOOK_SECRET` and a random part in the database, so the database alone signs nothing.
8. **The operator lists the hosts** in `KUMONREN_WEBHOOK_HOSTS`, such as `hooks.example.com, *.example.org:8443`. Without a port only the usual one of HTTPS or HTTP is open. They need `KUMONREN_WEBHOOK_SECRET` too. The list is checked again before each send. Without hosts nobody can set an address.

```json
{
  "type": "turn.done",
  "timestamp": "2026-12-24T18:00:00Z",
  "data": {
    "key_id": "5f0c2d6b8a914e37",
    "number": 12,
    "conversation": "orders",
    "turn_id": "9b1d…"
  }
}
```

With this the program reads `/api/v1/sessions/orders`, for a key of a team `/api/v1/teams/{team}/sessions/orders`.

## Alternatives
- **Any public address, refusing private ones after the name was resolved.** Programs of a company mostly stand inside its network, and there a check of the address refuses exactly them. A list of hosts allows them and nothing else.
- **The text of the answer in the message.** It saves one request and sends the words of people to whatever stands at the address.
- **A loop over the turns, as for Mattermost.** It reads every conversation that waits, every two seconds. The transaction that ends the turn knows it already.
- **A queue of our own.** ADR-0043 decided for Oban.

## Consequences
- A program can get a notification twice, with the same `webhook-id`, and in another order than the turns ended. It should answer first and work later.
- Each hub sends one after another. An address that answers slowly delays the others. About sixty that are down and take the whole five seconds keep one hub busy.
- While an address is off or down, its notifications come up in the queue every few minutes and wait again.
- Another `KUMONREN_WEBHOOK_SECRET` ends all secrets: each address has to be set again.
- There is no event for work that waits for acceptance, because nothing in Kumonren reports that yet.
- A restore switches every address off.
