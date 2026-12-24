# ADR-0065: A program asks an agent with a key of a person

Status: proposed 2026-12-24, together with its code. The owner asked for the function; this page says how it works. Builds on [ADR-0022](0022-background-start-check-and-revocation.md), [ADR-0054](0054-rights-of-a-person.md) and [ADR-0059](0059-agent-is-one-text-file.md).

## Context
A nightly script wants a report from an agent, and a monitoring system wants an alert looked into. Until now only a browser of a person or the one token of the local user could talk to the hub. A copied cookie or that token opens everything: boards, memories, skills and the approvals of the person.

## Decision
1. **A person makes a key for one agent**: their own, that of a team, or one written agent. It has a name, an end after at most 366 days and a limit in money. There is no key without an end or a limit. The answer shows the secret once; the database holds its SHA-256.
2. **A key acts for its owner and never adds a right.** Every request and every step of a turn asks again whether the owner may work, is still in the team and may use the agent. While no browser of the owner is open, their company has to confirm them, as for any other work without a browser.
3. **It opens only its own conversations.** The hub puts `key-<id>-` in front of the name that the program gives. The owner sees such a conversation under this longer name, like any other of theirs. A program can send a message, read the answer and the events, stop its turn and exchange files.
4. **A program is not the person.** It cannot answer a question of the agent, so an approval waits for the owner. A route is closed to programs unless `public_api` says otherwise, and a test walks through the routes.
5. **The key is one more payer.** Each model request counts for the owner, their teams and the key, so the limit is an ordinary limit of `usage` on the account `key/<id>`. The whole maximum of a request is held before it is sent, and the limit is never passed. The owner can change it.
6. **An ended key stops its work.** After a revocation or the last day the program is answered `401`, a running turn stops at its next step and a waiting one fails with `key_ended`.
7. **At most 120 requests in a minute**, then `429`. The count is in the row of the key, so all hubs share it.

```sh
curl https://kumoren.example/api/v1/sessions/orders/messages \
  -H "authorization: Bearer $KUMOREN_KEY" \
  -H "idempotency-key: 2026-12-24" \
  -H "content-type: application/json" \
  -d '{"text": "Which orders are late?"}'
```

## Alternatives
- **A robot account with rights of its own.** It outlives the person who made it, and somebody has to review its rights. A team may still want one; it needs its own decision.
- **Scopes such as `read` and `write` on the whole API.** A key that reads everything is as bad as a stolen session. A new permission can be added with the route that needs it.
- **A signed token that no table knows.** It needs no query, but cannot be revoked at once.
- **OAuth clients of the company.** Right for other companies' services, and heavy for a script. The provider would have to know every script.
- **A limit for each month.** A script that goes wrong would spend it again every month. Now a person has to look before it goes on.

## Consequences
- A person who has not let Kumoren work while they are away has keys that work only while they are signed in.
- An approval in a conversation of a program waits until the owner opens it. The program can be told ([ADR-0067](0067-notifications-for-programs.md)).
- When the owner writes into such a conversation, the key pays too, and nobody can go on there after the key ended.
- Turns and files of a program take the same queue, disk and file space as those of its owner.
- A message that is repeated after the limit was reached is answered `409 limit_reached`, also if it was stored before.
- A restore revokes every key: a backup may hold one that was revoked since.
- All hubs have to be new before the first key is made.
