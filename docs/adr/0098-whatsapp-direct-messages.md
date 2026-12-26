# ADR-0098: WhatsApp is the same bot behind a signed webhook

Status: proposed 2026-12-26. For [#341](https://github.com/i-Hun/kumonren/issues/341).

## Context
A person should reach their personal agent from WhatsApp as from Mattermost ([ADR-0055](0055-mattermost-direct-messages.md)). Meta offers the WhatsApp Business Platform: its Cloud API sends, and what people write comes only as calls to an address of ours. A bot may write freely only within 24 hours of the last message of a person; later only a message template that Meta approved goes out. Unofficial clients are not used.

## Decision
- WhatsApp is one more chat of the one bot of an installation, beside Mattermost, Slack, Telegram and Discord ([ADR-0097](0097-discord-direct-messages.md)). All rules of ADR-0055 hold.
- The hub takes `GET` and `POST` at `/webhooks/whatsapp`. A `POST` counts only with the signature of the app over its bytes (`X-Hub-Signature-256`). A message is stored before the call is answered; Meta repeats what was not, for up to seven days, and the id of a message makes a repeat harmless.
- Only messages to the number of the bot that are not of a group are read.
- An account is the id that WhatsApp gives a person for one business (`from_user_id`), so that a phone number that passes to somebody else does not carry the link with it. Where Meta sends no id, the number stands for it.
- The hub keeps when each account wrote last. More than 24 hours later nothing is sent: the result or the confirmation waits and goes out after the account writes. The web interface says so, on the page of the chat and in the conversation `whatsapp`.
- With a template set, it is tried once for each such silence. The button of a template only opens the chat: it is no message to the agent. So give the template a quick reply button.
- What Meta reports later as not delivered is shown in the same place. It is not sent again.
- Files that people send follow the file rules. Of what an agent hands over, pictures (JPEG, PNG up to 5 MB), PDF, Office and text files are sent; others stay in the conversation, and the bot says which.

## Alternatives
- Always sending a template with the text in it: Meta approves templates one by one and does not let them carry free text of an agent.
- Dropping what cannot be sent: the person would lose a result without knowing.
- A package for the Cloud API: the bot makes five calls.

## Consequences
- Meta must reach the hub over HTTPS from the internet. Open only the path `/webhooks/whatsapp` to it.
- The webhook tells nothing about a message that its writer changes or deletes: it starts as it was written.
- Several files sent together are several messages.
- A message that waits is tried at every pass of the bot.
- The number of everybody who wrote is kept, linked or not, to answer them.
- Meta's terms of the Business Platform have restricted providers of AI assistants since January 2026, and what they allow differs by country and changes. Read [the terms](https://www.whatsapp.com/legal/business-solution-terms) and decide whether your use is allowed before you set this up.
- The tests run against a stand-in of the Cloud API. Nothing was tried with WhatsApp itself.

## Set up
The official [WhatsApp Business Platform](https://developers.facebook.com/documentation/business-messaging/whatsapp/about-the-platform) only.

1. At developers.facebook.com create an app of the type Business, add WhatsApp and connect a WhatsApp Business Account with a phone number for the bot.
2. In Business Settings create a system user and a permanent token with `whatsapp_business_messaging`.
3. Set in the hub `KUMONREN_WHATSAPP_TOKEN` (that token), `KUMONREN_WHATSAPP_PHONE_ID` (the id of the number, not the number), `KUMONREN_WHATSAPP_APP_SECRET` (of the app) and `KUMONREN_WHATSAPP_VERIFY_TOKEN` (a random value of yours). No setting of another chat.
4. In the app, under WhatsApp, Configuration: the callback URL `https://YOUR-HUB/webhooks/whatsapp`, the verify token, and subscribe to the field `messages`.
5. Optional: create a utility template without variables, such as "Your agent has an answer for you." with a quick reply button "Show", and set `KUMONREN_WHATSAPP_TEMPLATE=name:language`, for example `agent_waiting:en_US`.
6. With company sign-in, step 3 of ADR-0055 applies.
7. Each person opens `/app/mattermost` (titled WhatsApp), gets a code and writes `link CODE` to the number of the bot.
