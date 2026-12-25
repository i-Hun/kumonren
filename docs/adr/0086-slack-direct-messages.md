# ADR-0086: Slack is the same bot over Socket Mode

Status: proposed 2026-12-25. For [#298](https://github.com/i-Hun/kumonren/issues/298).

## Context
A company on Slack should reach its personal agents as a company on Mattermost does ([ADR-0055](0055-mattermost-direct-messages.md)). Slack is a service outside the company. It sends each message once it is written; its history leaves out replies in threads and, without events, one call for each channel every few seconds is far over its limits.

## Decision
- An installation has one chat bot, of Mattermost or of Slack; with both set the hub does not start. All rules of ADR-0055 hold: linking, who is answered, confirmations, questions, files, a restore.
- The hub opens a websocket to Slack (Socket Mode). Slack needs no way into the hub and there is no signing secret. A new connection is opened every five minutes before the old one closes, and after one ends.
- A message is stored before it is acknowledged, and removed when it is handled. Slack repeats what was not acknowledged; the id of a message makes a repeat harmless. A message that is changed or deleted while it waits is changed or removed.
- A message in a thread of the direct channel is answered in that thread. `approve`, `deny` and a number answer a question from the channel or any of its threads.
- `stop` stops what runs in the conversation `slack`, on Mattermost in `mattermost`.
- Nothing in a text that the bot posts is a link with another name or a mention, Slack is told to fetch no address in it, and text of the model stands in code blocks.

## Alternatives
- Events over HTTP: the hub would have to be reachable from the internet, and hold a signing secret.
- Polling as with Mattermost: see the context.
- A bot of its own beside Mattermost: two links for one person and a second copy of the rules, for a company that uses both.

## Consequences
- What is written while the hub is down arrives only as long as Slack repeats it, about five minutes. It is not read afterwards: send it again.
- A text of more than 3500 characters is posted as several messages.
- The page to link an account is still `/app/mattermost` under that name, until the web interface is redesigned.
- The tests run against a stand-in of Slack. Nothing was tried with a real workspace.

## Set up
1. At api.slack.com/apps create an app "from a manifest" in your workspace:

```yaml
display_information:
  name: Kumonren
features:
  app_home:
    messages_tab_enabled: true
    messages_tab_read_only_enabled: false
  bot_user:
    display_name: Kumonren
oauth_config:
  scopes:
    bot: [chat:write, im:history, files:read, files:write]
settings:
  event_subscriptions:
    bot_events: [message.im]
  socket_mode_enabled: true
```

2. Under *Basic Information*, create an app-level token with the scope `connections:write`: `KUMONREN_SLACK_APP_TOKEN` (`xapp-…`).
3. Install the app to the workspace and copy the bot token: `KUMONREN_SLACK_BOT_TOKEN` (`xoxb-…`). The hub needs both and no Mattermost settings.
4. With company sign-in, step 3 of ADR-0055 applies.
5. Each person opens `/app/mattermost`, gets a code and writes `link CODE` to the app.
