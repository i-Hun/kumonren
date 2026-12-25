# ADR-0093: Telegram is the same bot with a long poll

Status: proposed 2026-12-25. For [#339](https://github.com/i-Hun/kumonren/issues/339).

## Context
A person should reach their personal agent from Telegram as from Mattermost ([ADR-0055](0055-mattermost-direct-messages.md)). Telegram is a service outside the company. A bot reads no history: it gets what is written as updates, over a webhook or from `getUpdates`, and Telegram keeps an update for up to 24 hours until the bot confirms it.

## Decision
- Telegram is one more chat of the one bot of an installation, beside Mattermost and Slack ([ADR-0086](0086-slack-direct-messages.md)): with two set the hub does not start. All rules of ADR-0055 hold: linking, who is answered, confirmations, questions, files, a restore.
- The hub asks with `getUpdates`, which waits for something to be written. Telegram needs no way into the hub. A message is stored before the next call confirms it, in the table where messages of Slack wait.
- Only private chats of people are read. Messages of groups, channels and bots are dropped.
- A command may have `/` before it. `/start CODE` links nothing: a link to the bot with a stranger's code would tie an account to them with one tap.
- Telegram delivers several files sent together as several messages. They become one, which is read two seconds after its last part.
- The bot sends no marks for Telegram to read. Code blocks, code and bold are named beside the text, so text of the model cannot be a link with another name. Previews of addresses are off.

## Alternatives
- A webhook: the hub would have to be reachable from the internet over HTTPS, with a second secret.
- Telegram beside another chat in one installation: links and waiting results would need to say which chat they belong to. Nobody has asked for two.
- A package for the Bot API: the bot calls four methods.

## Consequences
- What is written while the hub is down arrives, if it is back within a day.
- One hub polls. A second one, or a webhook set for the token, makes Telegram refuse the calls.
- Telegram tells a bot about no deletion: a message that waits still starts after its writer deleted it. A change of it is taken.
- A file that a person sends is at most 10 MB, as everywhere.
- Anyone on Telegram can write to the bot. Who is not linked is told only how to link.
- The page to link an account keeps the address `/app/mattermost` and is titled after the chat.
- The tests run against a stand-in of Telegram. Nothing was tried with Telegram itself.

## Set up
1. In Telegram write `/newbot` to [@BotFather](https://t.me/BotFather), give a name and a user name that ends in `bot`, and copy the token.
2. Optional: `/setjoingroups` to `Disable`, since the bot reads no group.
3. Set `KUMONREN_TELEGRAM_TOKEN` in the hub, and no setting of Mattermost or Slack.
4. With company sign-in, step 3 of ADR-0055 applies.
5. Each person opens `/app/mattermost` (titled Telegram), gets a code and writes `link CODE` to the bot.
