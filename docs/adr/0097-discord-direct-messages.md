# ADR-0097: Discord is the same bot over the Gateway

Status: proposed 2026-12-25. For [#340](https://github.com/i-Hun/kumonren/issues/340).

## Context
A person should reach their personal agent from Discord as from Mattermost ([ADR-0055](0055-mattermost-direct-messages.md)). Discord is a service outside the company. It gives direct messages to a bot only over a websocket, the Gateway: an HTTP endpoint of an application gets commands, not messages. A bot cannot list its direct channels. It can read the history of one whose id it knows.

## Decision
- Discord is one more chat of the one bot of an installation, beside Mattermost, Slack and Telegram: with two set the hub does not start. All rules of ADR-0055 hold: linking, who is answered, confirmations, questions, files, a restore.
- The hub opens the websocket, so Discord needs no way into the hub. It asks for the intent of direct messages only. Nothing said in a server reaches it, and no privileged intent is needed: Discord gives the text of a direct message to its bot.
- Messages of bots and webhooks and notices of Discord are dropped. A message is kept, in the table where those of Slack and Telegram wait, before the session counts it as received.
- After a connection ends, the hub resumes the session and Discord sends what was missed. When a session cannot be resumed, as after a restart of the hub, the hub reads the history of each channel that was written in before, up to a day back. A message is handled once, however often it arrives.
- The hub doubles the wait after each connection that fails, up to five minutes: Discord takes a token away after 1000 new sessions a day.
- Text of the model stands in code blocks, the bot mentions nobody and shows no preview of an address, and outside code blocks `](` is kept apart, so no text is a link with another name.
- A file of a message is read by the ids of its channel, message and file, because its address works only for a while. The token of the bot goes to the API and the Gateway of Discord and nowhere else.

## Alternatives
- Interactions over HTTP: the hub would have to be reachable from the internet, and a person would type a command for every message.
- A package for the Gateway: those on Hex bring their own supervision, cache and HTTP client, for a bot that uses three events.
- Keeping the session in the database to resume after a restart: Discord forgets it after a short time, and the history reaches further.

## Consequences
- What is written while the hub is down arrives, if it is back within a day, except the first message of someone who never wrote before. A change or deletion made meanwhile is not seen for a message that already waits.
- One hub holds the websocket. Several would each get every message and open no second turn, but they could post a reply twice.
- A text is posted in messages of up to 1900 characters. Each file is a message of its own, of at most 10 MB, as everywhere.
- A person and the bot need a server in common, and the person has to allow direct messages from it.
- Anyone in that server can write to the bot. Who is not linked is told only how to link.
- The page to link an account keeps the address `/app/mattermost` and is titled after the chat.
- The tests run against a stand-in of Discord. Nothing was tried with Discord itself.

## Set up
1. At [discord.com/developers/applications](https://discord.com/developers/applications) create an application.
2. Under *Bot*, copy the token, and leave the three *Privileged Gateway Intents* off. Optional: turn *Public Bot* off, so that only you can add the bot to a server.
3. Add the bot to the server of the company: under *OAuth2*, make an address with the scope `bot` and no permissions, and open it.
4. Set `KUMONREN_DISCORD_TOKEN` in the hub, and no setting of another chat.
5. With company sign-in, step 3 of ADR-0055 applies.
6. Each person opens `/app/mattermost` (titled Discord), gets a code and writes `link CODE` to the bot in a direct message.
