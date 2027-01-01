# Use Kumonren

Sign in at your company's address or at <http://127.0.0.1:4000/app/> with your install token.

## Chat

- **New conversation:** choose a personal or team agent and, if available, a model. Describe the task.
- Send corrections while it works, press **Stop**, or type `/help`.
- Move or cancel waiting messages. Switch models between turns.
- If enabled, dictate, or press **Talk with the agent**: a pause sends, speaking interrupts.
- See status and cost below the composer.
- Use the chat menu to rename or hide without deleting.
- **Branch from this message** or **Branch from this reply** copies text through that point into a new chat. The original stays unchanged; approvals and sandbox files stay behind. Copied text counts as outside input: sources aren't copied.
- Search chats or ask your agent. Results open at the matching turn.

Choose or write an answer before the default applies.

See [terminal chat](terminal-chat.md).

## Your instructions

Set tone, language and habits in **Your instructions** (`/app/instructions`, up to 4,000 characters). Only your personal agent receives them, starting with your next message. They grant no rights or exemptions from questions. Earlier versions remain available.

## Wiki

Enable **Wiki** (`/app/wiki`) with your administrator. A paid model collects dated quotes. Review costs, follow sources, edit or pause. Only you and your agent see personal pages.

Link a project to publish, confirm or revoke facts. Facts must match the entire message or note.

## Approvals

In **Autonomy**, **Limited** asks before sending messages on your behalf or making irreversible changes. **Full** (default) asks only about critical actions, such as file deletion, website sign-in or commands on your computer. **Yolo** does not ask by default. [All limits](agent-limits.md) and named approvers still apply. Personal settings do not affect team agents.

The card shows exactly what would be done: **Approve** it once or **Deny** it. A list or plan of calls is approved as a whole. Some tools need a named approver: see **Approvals**.

## Your accounts

**Your accounts** (`/app/connections`) connects, disconnects or skips tools such as GitLab. The agent sees only what you see.

## Files

Attach files with the paper clip and ask about them. Results come back as files under the answer. Limits: 10 MB per file, 10 files per message, 1 GB in total. Attaching needs an agent with a sandbox.

## Skills

Skills are instructions for jobs; [the curator](skill-curator.md) tidies them.

- Find available skills or write yours in **Skills** (`/app/skills`). **Import skills** creates drafts from a repository commit or archive.
- New versions start as drafts. **Send to review**. The publisher (you for personal skills) selects **Publish**, then **Put in use**.
- To change another's skill, open it and **Propose a change**. The answer is under **Proposed changes**.
- After multi-step work your agent may suggest a skill, in the web only. It is saved when you press **Keep for me**; a team's agent can also send it to the team for review.
- You can share your published skill with a team.

## Agents

In **Agents** (`/app/agents`), write an agent in your personal scope. Choose instructions, tools and skills, or **Start from** a template. Review, publish and put it in use as for [skills](#skills). Select it before sending your first message. Switching to or from a named personal agent needs a new conversation; branches keep the choice. Shared agents still switch between turns and never lend you their connections.

## Memory

[Named personal agents keep separate memories](memory.md#named-personal-agents). Default team memory is read-only. Saving after outside input needs approval. The report demo has no memory.

In **Memory**, search, add, correct or delete your records and see their sources. **Share** copies a record for team members; the sharer and team leads can edit or delete it. **Export** saves the list. See [how search works](memory.md).

## Your cards

Large work may become a project, which waits on **My board** for **Start plan** or **Discard**. You accept the project’s result, not each part.

[**Models**](task-evidence.md#choose-a-model): choose models by purpose and check costs.

## Team board

Under **Teams**, [create tasks](task-evidence.md) and choose [who checks results](result-check.md). Only leads set the board model. Direct, stop or continue executors from split-work cards.

Team threads allowed at `/app/mattermost` can receive schedule and card results.

## Spend

**Spend** (`/app/spend`) estimates costs from token counts and company prices, by conversation, model, day or month, for any span, with CSV export. Leads see their team. Daily or monthly limits reset in UTC. At 80% of a limit, the menu and start page warn you.

Choose a team under **Spend** to compare **Task outcomes**. Leads and administrators can compare two closed UTC months. Choose an earlier pre-adoption baseline yourself. Reads are logged. The comparison shows neither individual performance nor what caused a change.

A task counts once, when it reaches done. Older completions without a recorded date and imported history are unavailable. Human tasks count by final worker; agent tasks by who started the final attempt. Agent completions include automatic finishes. Only explicit acceptances count towards review figures. First pass means no send-back; returns count every send-back. Times include waiting from creation to completion or acceptance.

Estimated cost divides settled charges for accepted tasks by their count, including earlier attempts, goal cycles and judges, not later chat or held amounts. Missing links and unsettled requests can understate it. Each group needs three distinct people, checked separately for human work, agent completions, acceptances and contributing spend.

## Schedules and events

**Schedules and events** (`/app/schedules`) runs your agent with your rights and limits: once, by cron in a time zone, or on an event. Results can go to chat. View past runs, pause or remove schedules, see event addresses and secrets once. In a personal conversation, ask your agent to list, cancel, or start loops with run and spending limits, intervals and a stop condition. **Autonomy** decides whether it asks. The page shows why a loop ended and drops finished schedules after 30 days.

**Review every pull request.** Connect the forge in **Your accounts** and allow **Work while you are away**. Create an event trigger saying what to review and to reply in the pull request. Set **Only when this field**:

| Forge | Check | Field, values | In the forge |
|---|---|---|---|
| GitHub | HMAC in `x-hub-signature-256` | `action`: `opened, reopened, synchronize` | Webhook for pull requests, `application/json`, the secret |
| GitLab | Secret in `x-gitlab-token` | `object_attributes.action`: `open, reopen, update` | Webhook for merge requests, the secret token |

[Follow a personal task on GitHub](task-change.md).

## Action log

**Action log** (`/app/audit`) says who did what, newest first. Administrators, operators and auditors read all; team leads read their team's, from its page. Choose a person, an action or days, and **Download** saves your choice. It holds no secrets or message text, and records its own reading.

## Elsewhere

- **Mattermost, Slack, Telegram, Discord, Microsoft Teams or WhatsApp:** get a code at `/app/mattermost`, then send `link CODE`. Ask, `stop`, `help`, and approve by button or with `approve CODE`, `deny CODE`. The agent can write first with consent (WhatsApp: within 24 hours of your message). An answer that fails to arrive for six hours stays on the web.
- **Shared threads** (Mattermost, Slack, Telegram) take mentions; answer questions in your next one. If enabled, your mention's text files are read and kept in your conversation (3, 20,000 characters; Telegram: one, captioned), and a card needs your `yes`/`no` mention within an hour (Telegram: reply). Replies arrive at most once; the web shows them, read-only.
- **Work while you are away** (`/app/background`) lets agents finish work after you close the browser.
- **Keys for programs** (`/app/keys`) let your scripts ask your agent, also as an OpenAI API at `<hub>/v1`. It also takes an address to tell when work ends or waits.
- **A code editor** (ACP): after `kumonren login URL`, run `kumonren acp`.
