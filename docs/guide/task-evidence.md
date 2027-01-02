# Team board

A team lead or administrator adds people to a team under **Teams**. Each team has a board.

**Board** groups tasks in five columns. Use **Table** for the list, or **Show cancelled** to see cancelled tasks. Open a card to see its details without leaving the board. Drag the grip or use the **Move** menu. Order within a column is shared. Moving between columns asks the hub to perform the named action. Confirm before the agent starts using your budget.

Higher **Priority** starts first. **Suggest a clearer card** waits for **Accept**.

1. Choose **+** in any column to add a task to **To do**. Give it a title, what to do, and who does it: a member or the agent.
2. For the agent choose [who checks the result](result-check.md).
3. **Waits for** holds a task back until others are done.
4. Check the [model](#choose-a-model) for an agent, then **Start** the task or **Schedule** it for later.

A task in review waits for a person: **Accept** it, or **Send back** with what to change.

## Choose a model

Open **Models** for personal settings or select a team. Members see settings; leads can edit them and see costs. Recent requests show the source, chosen and actual models (including spares), estimated charges and outstanding holds. Retries keep their choice. Unavailable models stop work.

[Backup and restore](../BACKUP.md).

- Chat uses your explicit choice, chat setting or [first configured model](model-providers.md#which-model-starts-a-chat), in order. Existing conversations keep their model, even after summaries.
- Subagents inherit from the lead; specialists inherit from subagents. Split tasks prefer board settings. Reviews and verification inherit from cards.
- Judges and scheduled conversations default to the operator model; summaries default to the conversation model.
- Wiki facts (personal, wiki on) default to the operator model; an unavailable choice pauses collection. Team sharing and memory search don't use this choice.

**Board model** sets the default. Cards show the source: a card override, board setting or originating chat, in order. Set several cards together when planning. Choose missing models before starting.

Check the model in the confirmation before starting or scheduling team work. If someone changes it first, refresh the card and confirm the new choice. Changing the effective model cancels a pending schedule.

Keep ideas in **Drafts**, take cards yourself or assign them to the agent. Ready agent cards start automatically in parallel conversations using the displayed model. Choose a model if missing or unavailable.

Correct work and answer questions in comments. Open the run conversation for approvals. Accept the summary and files or return them with feedback. A limit, an action or three failures block it. **Unblock** retries it. The originating chat receives questions, blocks and results.

Unassigned plans stay in their chat. Continue there with the displayed model. After lease expiry, choosing a model restores readiness and preserves history.

An attempt keeps its model through every cycle of a goal. After release or **Unblock**, you can choose another model before starting again. Open the card to compare attempts, their models and estimated costs. A missing cost does not mean the work was free. Personal tasks can share a chat turn. A lead and its split executors share one bill, so the history shows no separate price for those attempts.

## Review a task with evidence

Choose **A person** and **Require evidence**. Write the acceptance criteria in the body. In the API, use `"check": {"by": "person", "evidence": true}`. The older `[evidence-required]` marker on its own first line still works at `read` or `reversible` installation autonomy. Changing autonomy later does not remove review.

The agent must include at least one separate line like these in its result:

```text
Test result: All 12 export tests passed.
Screenshot: https://files.example.org/export.png
Pull request: https://git.example.org/team/reports/pull/42
```

Use nonblank test output or a single HTTPS link with a domain name and no credentials. No part of the domain name may start with `xn--` in any combination of uppercase and lowercase letters, even for valid Punycode. Links open only when clicked.

Without evidence, even a passed goal is blocked: **Unblock** and **Start** again. Compare the evidence with the criteria before accepting. **Send back** requires a note; the next **Start** on this task gives the agent that note and its previous work.

## Let an agent review a team card

At `full` autonomy choose **Another agent** when you create the card. In the API, `check` takes the same settings, or use this body (the JSON must be one line):

```text
[agent-review]
{"reviewer":"company/export-reviewer","checks":["totals","rounding"],"max_attempts":3,"deadline":1893456000,"budget_micro":500000}
Export the invoice totals. Include the inputs and rounded figures for each invoice.
```

Publish a reviewer with access to the evidence in Skill Hub. Opting in at creation fixes the body and assignment. On older or imported cards the marker remains ordinary text. At `read` or `reversible` use human review instead.

After each submission with [evidence](#review-a-task-with-evidence), the hub opens a separate conversation as the starter. The reviewer gets the stored result, criteria and a revision line identifying the card, attempt and result. It must copy that line, answer `Approve` or `Changes`, report `PASS` or `FAIL` for each check in order and give a `Feedback:` line. Completion requires approval with all checks passing. **Accept** cannot replace it. An agent’s assessment neither runs CI nor verifies a mutable link.

A failed check, requested changes or a member's **Send back** with a note starts another attempt on the same card with the feedback and previous result. The starter must still have access. Use **Cancel** to end the task.

### Require verification or pre-merge review

Omit `work_class` for the single reviewer above. Existing cards keep their original policy. For a new card choose one of these configurations on the second line:

```json
{"work_class":"result","verifier":"company/export-verifier","checks":["totals"],"max_attempts":3,"deadline":1893456000,"budget_micro":500000}
```

`result` requires the named verifier to approve the submitted evidence. For a change, pin the repository (`owner/name`), positive pull request number and full 40-character lowercase hexadecimal Git head at creation:

```json
{"work_class":"change","verifier":"company/export-verifier","reviewer":"company/code-reviewer","repo":"acme/export","pull":42,"head_sha":"1234567890abcdef1234567890abcdef12345678","checks":["totals","regressions"],"max_attempts":3,"deadline":1893456000,"budget_micro":500000}
```

Use exactly the fields shown. Unknown classes, extra or duplicate fields, and missing or invalid pins are refused. Publish both agents first. They must have different `scope/name` identities, neither the worker's. Different versions of the same agent do not count.

The worker must include this additional line exactly once for the example change:

```text
Change: acme/export#42@1234567890abcdef1234567890abcdef12345678
```

Only after verification passes does the independent pre-merge reviewer get the submission. Both agents use the attempt’s model and the answer format above, including stage and pin on the revision line. The hub checks both opening turns, recorded agents, exact submission and attempt. Retries require fresh verdicts even for identical results.

**Done is not a merge.** The hub checks agent answers against the member's pin, not live host state, CI or ownership of agent accounts. A new head needs a new card. Recheck the current head and required approvals at the external merge gate. The separate [personal change tool](task-change.md) can open or follow a PR, not merge it.

Set 1–32 distinct check names (up to 100 characters each), 1–100 attempts including the first, a future Unix deadline in seconds and a positive budget in micro-units. All stages share these limits. The budget and attempt estimates count charges and holds for work, goal cycles, judges, verification and review. Monthly outcomes count only settled charges. The hub checks limits during settlement, not per request.

Two consecutive returns with identical results or feedback stop retries. Missing or stale evidence, or a submission too long to fit the 32,000-character review message, cannot pass. Open the card for the stop reason, attempts, results and feedback. If a reviewer failed or answered in another form without judging the result, a person can accept or return it. If a limit, a permission rule or quarantine stopped the reviewer, the card stays held instead. A returned card goes to the agents again.

For personal cards see [agent review](personal-review.md).
