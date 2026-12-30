# Use Kumonren

Sign in at your company's address or at <http://127.0.0.1:4000/app/> with your install token.

## Chat

- **New conversation:** choose a personal or team agent and, if available, a model. Describe the task.
- Send corrections while it works, press **Stop**, or type `/help`.
- Move or cancel waiting messages. Switch model or agent between turns.
- If enabled, dictate, or press **Talk with the agent**: a pause sends, speaking interrupts.
- See status and cost below the composer.
- Use the chat menu to rename or hide without deleting.
- **Branch from this message** or **Branch from this reply** copies text through that point into a new chat. The original stays unchanged; approvals and sandbox files stay behind. Copied text counts as outside input: sources aren't copied.
- Search chats or ask your agent. Results open at the matching turn.

Choose or write an answer before the default applies.

## Your instructions

Set tone, language and habits in **Your instructions** (`/app/instructions`, up to 4,000 characters). Only your personal agent receives them, starting with your next message. They grant no rights or exemptions from questions. Earlier versions remain available.

## Wiki

Enable **Wiki** (`/app/wiki`) with your administrator. A paid model collects dated quotes. Review costs, follow sources, edit or pause. Only you and your agent see personal pages.

Link a project to publish, confirm or revoke facts. Facts must match the entire message or note.

## Approvals

In **Autonomy**, **Limited** asks before sending messages on your behalf or making irreversible changes. **Full** (default) asks only about critical actions, such as file deletion, website sign-in or commands on your computer. **Yolo** does not ask by default. The [company limit](operator.md#autonomy) and named approvers still apply. Personal settings do not affect team agents.

The card shows exactly what would be done: **Approve** it once or **Deny** it. A list or plan of calls is approved as a whole. Some tools need a named approver: see **Approvals**.

## Your accounts

Use **Your accounts** (`/app/connections`) to connect, disconnect or skip tools such as GitLab. The agent sees only what you see.

## Files

Attach files with the paper clip and ask about them. Results come back as files under the answer. A file may have 10 MB, a message 10 files, and all your files together 1 GB. Attaching works only where your agent has a sandbox.

## Skills

Skills are instructions for jobs; [the curator](skill-curator.md) tidies them.

- Find available skills or write yours in **Skills** (`/app/skills`). **Import skills** creates drafts from a repository commit or archive.
- New versions start as drafts. **Send to review**. The publisher (you for personal skills) selects **Publish**, then **Put in use**.
- To change somebody else's skill, open it and **Propose a change**. The answer is under **Proposed changes**.
- After work with several steps your agent may suggest a skill, in the web only. It is saved when you press **Keep for me**; a team's agent can also send it to the team for review.
- You can share a skill that you publish with a team.

## Agents

**Agents** (`/app/agents`) shows published descriptions. A company-wide share advertises a team agent. To run it, use your team's agent or ask for a share with you or your team. Agents never lend you their connections.

- Choose an available agent at the start or between turns.
- With write access, edit tools and skills or **Start from** `coder`, `on-call` or `planner`. **Save draft** checks availability. Review, publish and restore versions as for skills.

## Memory

Your personal agent can remember facts across conversations. By default it recalls up to 20 records (8,000 characters): word matches first, then recent records. Team agents only read. Saving after outside input needs approval. The report demo has no memory.

In **Memory**, see record sources and search, add, correct or delete your records. **Share** copies a record for team members to see; the sharer and team leads can edit or delete it. **Export** saves the list. Search matches words by default.

## Your cards

Large work may become a project, which waits on **My board** for **Start plan** or **Discard**. You accept the project’s result, not each part.

[**Models**](task-evidence.md#choose-a-model): choose models by purpose and check costs.

## Team board

Under **Teams**, [create tasks](task-evidence.md) and choose [who checks results](result-check.md). Only leads set the board model. Direct, stop or continue executors from split-work cards.

## Spend

**Spend** (`/app/spend`) shows estimated costs by conversation, model, day or month and exports them as CSV. Choose all time or a recent span. Estimates use token counts and your company's prices. Leads also see their team. Daily or monthly limits reset in UTC. At 80% of a limit, the menu and start page warn you.

Choose a team under **Spend** to compare **Task outcomes**. Leads and administrators can compare two closed UTC months. Choose an earlier baseline from before adoption yourself. Reads are logged. The comparison shows neither individual performance nor what caused a change.

A task counts once, when it reaches done. Older completions without a recorded date and imported history are unavailable. Human tasks count by final worker; agent tasks by who started the final attempt. Agent completions include automatic finishes. Only explicit acceptances count towards review figures. First pass means no send-back; returns count every send-back on those tasks. Times include waiting from creation to completion or acceptance.

Estimated cost divides settled charges for accepted tasks by their count, including earlier attempts, goal cycles and judges, not later chat or held amounts. Missing links and unsettled requests can understate it. Each group needs three distinct people, checked separately for human work, agent completions, acceptances and contributing spend.

## Schedules and events

**Schedules and events** (`/app/schedules`) starts an agent without you: once, again and again by a cron expression in a time zone, or when another program sends an event. Each start is a message from you, with your rights and limits; its result can go to your chat. The page shows the past starts, pauses and removes. For events it shows the program's address and secret once. Your agent can also schedule, if asked.

**Review every pull request.** Connect the forge in **Your accounts** and allow **Work while you are away**. Create an event trigger specifying what to review and where to reply (in the pull request). Set **Only when this field** as follows:

| Forge | Check | Field, values | In the forge |
|---|---|---|---|
| GitHub | HMAC in `x-hub-signature-256` | `action`: `opened, reopened, synchronize` | Webhook for pull requests, `application/json`, the secret |
| GitLab | Secret in `x-gitlab-token` | `object_attributes.action`: `open, reopen, update` | Webhook for merge requests, the secret token |

[Follow a personal task on GitHub](task-change.md).

## Action log

**Action log** (`/app/audit`) says who did what, the newest first. An administrator reads all of it, a lead of a team what is of their team, from the page of the team. Choose a person, an action or days, and **Download** saves your choice. It holds no secrets or message text, and records its own reading.

## Elsewhere

- **Mattermost, Slack, Telegram, Discord, Microsoft Teams or WhatsApp:** get a code at `/app/mattermost`, then send `link CODE`. Ask, press Approve or Deny (or send `approve CODE`, `deny CODE`), `stop` or `help`. The agent can write first with consent (WhatsApp: within 24 hours of your message). Mattermost, Slack and Telegram also support mentions in shared threads.
- **Work while you are away** (`/app/background`) lets agents finish what you asked for after your browser is closed.
- **Keys for programs** (`/app/keys`) let your scripts ask your agent, also as an OpenAI API at `<hub>/v1`. The same page takes an address that hears when work in any of your conversations ends or waits for you.
- **A code editor** (ACP): after `kumonren login URL`, run `kumonren acp`.
