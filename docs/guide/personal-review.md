# Let an agent finish a personal card

When installation autonomy is `full`, assign a personal card to the agent and choose [**Another agent**](result-check.md). Pick a reviewer and add a file if the agent must deliver one. You can also set `check` through `POST /api/v1/board`. If you use the older `[agent-review]` marker instead, omit `work_class` and add `"artifact"` to require a file:

```text
[agent-review]
{"reviewer":"company/code-reviewer","checks":["totals"],"artifact":"report.py","max_attempts":3,"deadline":1893456000,"budget_micro":500000}
Write a script that prints the invoice totals. Include a test result.
```

The card starts by itself. The agent must send `report.py` with the file tool, add a `Usage:` line and include [evidence](task-evidence.md). The reviewer is a different agent in its own conversation. A missing file or usage line, a failed check or requested changes start the next attempt on the same card with that feedback. After approval the card is **Done**; download the file from its last attempt. Each attempt shows your own estimated cost, including failed ones. Editing the body is refused. If you return a card because no agent could judge it, the agents check its next result again.

To let the card open its own pull request, add a [standing change](task-change.md#let-a-card-open-its-own-pull-request).

With a [pinned change](task-change.md), the agent must also call `task_change` in the same attempt until no check is pending. Failed or unfinished workflows and requested changes return to it. A pin made after the card started counts from then on. The observed pull request and head are part of what the reviewer approves. A push after that observation is not seen, so check the head again before you merge.