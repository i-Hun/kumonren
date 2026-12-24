# ADR-0065: A program asks an agent with a key

Status: proposed 2026-12-24, together with its code. The owner asked for the function; this page says how it works. Builds on [ADR-0022](0022-background-start-check-and-revocation.md), [ADR-0054](0054-rights-of-a-person.md) and [ADR-0059](0059-agent-is-one-text-file.md).

## Context
A nightly script wants a report from an agent, and a monitoring system wants an alert looked into. Until now only a browser of a person or the one token of the local user could talk to the hub. A copied cookie or that token opens everything: boards, memories, skills and the approvals of the person.

## Decision
1. **A key asks one agent and belongs to a person or to a team.** A person makes a key for their own agent or for that of a team of theirs. An administrator makes a key that belongs to a team and asks its agent. Either may name one written agent, and has a name, an end after at most 366 days and a limit in money. The answer shows the secret once; the database holds its SHA-256.
2. **A key never adds a right.** Every request and every step of a turn asks again. The key of a person needs that person: active, still in the team and, without an open browser, confirmed by their company. The key of a team depends on nobody. It acts as `service-<id>`, a member of this team until the key is revoked.
3. **It opens only its own conversations.** The hub puts `key-<id>-` in front of the name that the program gives. A program can send a message, read the answer and the events, stop its turn and exchange files.
4. **A program answers no question of the agent.** An approval waits for the owner of the key, who sees the conversation like any other of theirs. For the key of a team it waits for a lead of that team: they enter its conversations, and the action log names them. A member or an administrator does not. A route is closed to programs unless `public_api` says otherwise, and a test walks through the routes.
5. **The key is one more payer.** Each model request counts for the owner, their teams and the key, so the limit is an ordinary one of `usage` on the account `key/<id>`, and is never passed. A person changes it for their own keys, an administrator for those of teams.
6. **An ended key stops its work.** The program is answered `401`, a running turn stops at its next step and a waiting one fails with `key_ended`. A lead ends the keys of their team, an administrator sees and ends every key, and disabling a person ends theirs for good.
7. **At most 120 requests of one owner in a minute**, with all their keys and hubs together, then `429`. A key that ended does not count. A body that is too large is answered `413`.

```sh
curl https://kumoren.example/api/v1/sessions/orders/messages \
  -H "authorization: Bearer $KUMOREN_KEY" \
  -H "idempotency-key: 2026-12-24" \
  -H "content-type: application/json" \
  -d '{"text": "Which orders are late?"}'
```

## Alternatives
- **Scopes such as `read` and `write` on the whole API.** A key that reads everything is as bad as a stolen session. A new permission can come with the route that needs it.
- **Every member answers for the key of a team.** Then each of them could allow what its program started. A role for this alone can come later.
- **A signed token that no table knows.** It cannot be revoked at once.
- **OAuth clients of the company.** Heavy for a script.
- **A limit for each month.** A script that goes wrong would spend it again every month. Now a person has to look before it goes on.

## Consequences
- A person who has not let Kumoren work while they are away has keys that work only while they are signed in.
- Nobody is told yet that an approval waits, and a team without a lead has nobody to answer.
- Whoever writes into such a conversation spends from the key, and nobody can go on there after it ended.
- Turns and files of a program take the same queue and space as others.
- A message repeated after the limit was reached is answered `409 limit_reached`, also if it was stored before.
- A restore revokes every key: a backup may hold one that was revoked since.
- All hubs have to be new before the first key is made.
