# Limit the agents of a team or a card

By default an agent does its work without asking, within the [company level](operator.md#autonomy) and the rights of its person. A team and a card can narrow this. No limit is set until somebody sets one.

| Limit | What waits for a person |
|---|---|
| **No limit** | What the company level and the person's own settings ask about |
| **Ask before what cannot be undone** | Irreversible actions, messages sent on someone's behalf, new schedules and commands on their computer |
| **Ask before every change** | Reversible changes too |

Under either limit, a person also accepts the result of a card.

## Which limit holds

The strictest one: of the company, the team, the card, and on a personal board the [person's settings](person.md#approvals). None of them can widen another. Tools with a named approver wait for that person at every level.

A card that an agent makes while it works on a limited personal card has the same limit, also as a part of a project. So does a part of its work that it splits off, on a team board too. A person accepts the results of these cards as well; until they answer, the agent that split a part off can still continue it. An agent under a limit cannot change a card that runs with more autonomy; it asks the person.

The card shows each limit, the one that holds and what its agent asks about. In the API this is the `autonomy` field of the card.

## Critical actions in a team

The agent of a team asks before a critical action, such as a connected tool that deletes. In a team conversation, only its owner answers the extra question. On a shared team card, a member or lead asked on behalf of the card can also answer while they can still act on that card. When an approval rule names people, they answer instead.

Existing teams ask after an upgrade too. An unattended card waits for an eligible answer; if the question expires, the action does not happen.

A team lead can switch off only this extra question on the team's page, or with `PUT /api/v1/teams/{team}/autonomy/critical` and `{"ask": false}`. The company level, team and card limits, and named approvers still apply. The action log records who switched it. A restore switches it on again for every team.

## Set a limit

- **Team:** open the team's page. A team lead changes the limit; members see it. It covers all work of agents in the team, not only cards.
- **Card:** open the card. Its owner, or any member on a team board, changes its limit.

Limits change only in a person's browser. A request with an API key or an agent's token is refused. `PUT` accepts `{"level": "reversible"}`, `"read"` or `null` for no limit:

- `/api/v1/teams/{team}/autonomy`
- `/api/v1/teams/{team}/board/{task}/autonomy`
- `/api/v1/board/{task}/autonomy`

## When a limit changes

It holds at once, after a restart too:

- The next call of a running or queued card follows it. A call that was already sent stays sent.
- A question that was already asked still waits for its answer.
- A card that ends under the limit waits for a person, even if it was made before. If the limit is removed first, the card ends as it would have without it.

The action log records who changed a limit, from what to what. It also records the level that let an agent go on without a question when it called a connected tool, sent a message, saved a memory, changed a schedule or ran a command on a person's computer. A [restore](../BACKUP.md) keeps the stricter of the limits in the backup and in the rights file.
