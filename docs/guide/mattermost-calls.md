# Voice in a Mattermost call

Live voice is off by default. The bot joins an **existing** call in a shared Mattermost channel, after a linked participant writes `@bot join call` and the bot posts a notice. Use the actual bot username. To disconnect it, the requester or another linked participant can write `@bot stop call` in the channel. A spoken “stop,” “join call,” or “approve” is ordinary input to the shared conversation; it cannot control the call or authorize an action.

## Install and enable

1. Install official Calls **1.12.9 or a later stable 1.x release** on every Mattermost node. The authenticated `/api/v4/plugins/webapp` must report that version for `com.mattermost.calls`. The hub and worker need a trusted HTTPS certificate and reachable ICE candidates. Check browser audio first.
2. Enable Calls in the channel and use a non-admin bot; no Test Mode is needed. Only requests posted since the call began can summon it. The worker binds its join to that call's post, so it cannot start a replacement call. Capture waits for roster membership and WebRTC readiness.
3. Configure the existing Mattermost bot integration. Add the bot to the channel, allow sharing for the channel in `/app/mattermost`, and link the participants' Mattermost accounts to active Kumonren people. Configure both [transcription and speech providers](#voice-providers).
4. Build and install the optional worker on [Linux](#native-linux) or for [Compose](#compose-with-a-local-image). The shipped hub image does not include the worker or FFmpeg.

The worker opens no listener and uses the bot credentials already configured in the hub, passed over a private process pipe. Without `KUMONREN_MATTERMOST_CALLS_WORKER`, `join call` and `stop call` go to the ordinary written shared-channel handler. Remove the setting and restart the hub to disable voice.

### Native Linux

Use Go 1.26 or later and install FFmpeg with its MP3 decoder and `libopus` encoder available in `/usr/bin` or `/bin`:

```sh
cd workers/mattermost-calls
CGO_ENABLED=0 go build -trimpath -o mattermost-calls .
sudo install -m 0755 mattermost-calls /usr/local/bin/mattermost-calls
```

Set `KUMONREN_MATTERMOST_CALLS_WORKER=/usr/local/bin/mattermost-calls` in the hub environment and restart it.

### Compose with a local image

Build the worker for the hub's Linux architecture; skip `sudo install`. Place `Dockerfile.calls` beside the binary:

```dockerfile
ARG HUB_IMAGE
FROM ${HUB_IMAGE}
USER root
RUN apk add --no-cache ffmpeg
COPY --chmod=0755 mattermost-calls /usr/local/bin/mattermost-calls
USER 10001
```

Set `HUB_IMAGE` to the exact base hub image in use (tag or digest). Run this beside the Dockerfile and binary. Do not distribute the derived image.

```sh
docker build --build-arg "HUB_IMAGE=$HUB_IMAGE" -f Dockerfile.calls -t kumonren-hub-calls:local .
```

Save this override as `calls.local.yaml` alongside `deploy/compose/compose.yaml`:

```yaml
services:
  hub:
    build: !reset null
    image: kumonren-hub-calls:local
    pull_policy: never
    environment:
      KUMONREN_MATTERMOST_CALLS_WORKER: /usr/local/bin/mattermost-calls
```

From `deploy/compose`, select the local image explicitly when restarting the existing hub:

```sh
docker compose -f compose.yaml -f calls.local.yaml up --detach --wait --no-deps --no-build hub
```

Keep existing overlays before `calls.local.yaml`. For [team installations](team-setup.md), retain the project name, `--env-file compose.env`, and `team.yaml`. Remove the local override to restore the base image.

The worker has a cleared environment and minimal `PATH`; it does not inherit `SSL_CERT_FILE`. For a private CA, install it in the worker's system trust store (inside the hub container for Compose), or point `KUMONREN_MATTERMOST_CALLS_WORKER` to a trusted wrapper that sets `SSL_CERT_FILE` and `exec`s the worker. The hub must also trust the CA.

Older or unverifiable Calls versions, including 1.11.7, cannot join normally enabled channels. The legacy path requires **Test Mode**, a channel that is not Calls-enabled, and a non-administrator bot that cannot start a call. Do not change these restrictions during a live call. Upgrade the plugin for ordinary enabled channels instead of using an enable/start/disable sequence.

## Voice providers

On a personal installation with web setup enabled (`KUMONREN_MODEL_SETUP=ui`), open **Model, chat and voice** (`/app/setup`). Choose an OpenAI-compatible provider separately for **Transcription** and **Speech**. Enter its model, API key, price, and (for speech) voice. Transcription is priced per minute and speech per million characters, both in millionths of a dollar. Saving restarts the hub. The same providers serve dictation, read-aloud, and Mattermost Calls.

The web settings offer OpenAI and the exact endpoints already trusted by the operator. To offer another provider, set `KUMONREN_MEDIA_SETUP_URLS` to a comma-separated list of approved base URLs up to the API version, such as `https://voice.example/v1`. Endpoints set by the operator for transcription and speech are also offered. Only add addresses you trust with recordings, text, and their provider keys; do not put credentials in a URL. Keys are kept in the installation vault and cannot be read back. A different address requires its own key.

Without personal web setup, configure providers with the `KUMONREN_TRANSCRIPTION_*` and `KUMONREN_SPEECH_*` environment settings. On personal installations, a saved choice (including **Off**) takes precedence over the environment.

## What participants share

The bot's notice is a channel post. While joined, the bot transcribes linked, admitted speakers with permission to start a turn. The audio is not stored by Kumonren; it goes to the configured transcription provider as it does for dictation. The transcript and final answer remain in a separate shared-context conversation for each speaker, under that speaker's permissions and spend limits. The model does not receive private conversations, files or memory. Everyone listening in the call can hear a spoken answer. Do not speak anything private while the bot is present. Mute or leave to avoid transcription.

A voice connection lasts at most 15 minutes. The bot disconnects if the last human leaves or live membership cannot be verified. It listens for short utterances separated by pauses and does not listen while it speaks. Long answers are not read aloud in part. Any approval follows the ordinary written approval flow; neither approval prompts nor tool output are read aloud.

## Rehearse on a local stand

Use a compatible local Mattermost Entry server with Calls 1.12.9 and an enabled Calls channel. Use distinct, genuinely signed-in browser sessions: two linked people and an unlinked person. Create a fresh shared channel and use short, distinct requests so that their results can be recognized in both the call and the hub.

1. Before starting a call, send `@bot join call` as a linked user; no call should start. Start a call as an ordinary channel member. Have the other people join. An unlinked author or linked channel member *outside the call* cannot make the bot join; nor does joining the call itself summon the bot.
2. From inside the call, one linked person sends `@bot join call` in the browser. Observe that the disclosure is posted before the bot joins. Speak two distinguishable requests at the same time, one per linked person, then pause. Check the two separate transcripts and accepted turns in their respective Kumonren conversations, both audible final answers, and each person's own spend. Check that the unlinked person's speech generates no transcript, turn or charge.
3. Leave a written approval pending for one person. Speak `approve` and its code, then `stop` and `join call`. Confirm that the approval is still pending, the bot stays connected, and the words only appear as voice input. Finish the approval separately, through its written route.
4. Type `@bot stop call`; the bot leaves and does not rejoin on a call event. If the author of a spoken answer leaves while the bot is speaking and another human remains, only that answer stops. With another written join, have all humans disconnect and check that the bot does not keep the call open. Repeat and terminate the worker process instead; it must not rejoin or speak a response after that. With sharing off or the worker setting unset, a new request must not connect it.

Use `go test ./...` and `go vet ./...` in `workers/mattermost-calls` for local transport checks. They use no Mattermost account. The hub's `hub/calls_voice_test` covers admission and the exact outcome selected for playback.
