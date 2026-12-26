# ADR-0099: Microsoft Teams calls the hub, as the same bot

Status: proposed 2026-12-25. For [#299](https://github.com/i-Hun/kumonren/issues/299).

## Context
A person should reach their personal agent from Teams as from Mattermost ([ADR-0055](0055-mattermost-direct-messages.md)). Teams has no connection that a bot could hold open and no history that it could ask for without a certificate: the [Bot Connector of Microsoft calls the bot](https://learn.microsoft.com/en-us/azure/bot-service/rest-api/bot-framework-rest-connector-authentication) over HTTPS.

## Decision
- Teams is one more chat of the one bot of an installation: with two set the hub does not start. Linking, who is answered, confirmations, questions, `stop` and a restore are those of ADR-0055. The conversation is `teams`.
- `POST /webhooks/teams` is the only route. A call is taken only with a token that Microsoft signed with `RS256` for this application, that names the server in the activity, is in its time, and whose key stands for Teams. The keys are kept a day; an unknown one makes the hub ask again, at most every five minutes.
- Only what a person writes in the personal chat of the one tenant of the settings is read. Channels, group chats and other tenants are dropped.
- A message is stored before the call is answered, in the table where those of Slack wait, so a repeated call opens no second turn. A change or deletion of one that waits is taken.
- The hub answers at the server that the activity names, and keeps it for each chat, with a token of the application.
- Text of the model stands in code blocks, in the format `extendedmarkdown`.
- No packages: the bot calls three addresses of Microsoft.

## Alternatives
- The Bot Framework SDK: none for the BEAM.
- A process of another language in front of the hub: a second thing to run, with the secret of the application.
- Certificate credentials, and with them files: more to set up for every installation, for something that nobody asked for yet.

## Consequences
- The hub has to be reachable from the internet at `/webhooks/teams` over HTTPS with a public certificate. Nothing else of it has to be.
- While the hub is down Microsoft keeps nothing for long: send it again.
- Files do not pass. A message with an attachment is refused and names it; files of an answer are named and stay in the conversation on the web. Microsoft gives a file to a bot only with a certificate, and posts one only after the person accepts it.
- Tokens come from the public cloud of Microsoft. Government clouds are not set up.
- The page to link an account keeps the address `/app/mattermost` and is titled after the chat.
- The tests run against a stand-in of Microsoft. Nothing was tried with Teams itself.

## Set up
1. In the [Azure portal](https://portal.azure.com/) create the resource *Azure Bot*, of the type *Single Tenant*.
2. Under *Configuration* copy the *Microsoft App ID* and the *App Tenant ID*, and set the *Messaging endpoint* to `https://<address of the hub>/webhooks/teams`.
3. From *Manage* beside the App ID, under *Certificates & secrets*, make a client secret. It expires: set a new one before that day.
4. Under *Channels* add *Microsoft Teams*.
5. Set `KUMONREN_TEAMS_APP_ID`, `KUMONREN_TEAMS_APP_PASSWORD` (the secret) and `KUMONREN_TEAMS_TENANT_ID` in the hub, and no setting of another chat.
6. Put this as `manifest.json` in a zip with the icons `color.png` (192×192) and `outline.png` (32×32), with your addresses and, in both places, your App ID:

```json
{
  "$schema": "https://developer.microsoft.com/json-schemas/teams/v1.20/MicrosoftTeams.schema.json",
  "manifestVersion": "1.20",
  "version": "1.0.0",
  "id": "APP-ID",
  "developer": {"name": "Company", "websiteUrl": "https://example.com", "privacyUrl": "https://example.com/privacy", "termsOfUseUrl": "https://example.com/terms"},
  "name": {"short": "Kumonren"},
  "description": {"short": "Ask your agent", "full": "Your personal agent of Kumonren."},
  "icons": {"color": "color.png", "outline": "outline.png"},
  "accentColor": "#FFFFFF",
  "bots": [{"botId": "APP-ID", "scopes": ["personal"], "supportsFiles": false}]
}
```

7. Upload the zip in the Teams admin center under *Manage apps*.
8. With company sign-in, step 3 of ADR-0055 applies.
9. Each person opens `/app/mattermost` (titled Microsoft Teams), gets a code and writes `link CODE` to the app.
