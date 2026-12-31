# Speech, images and video

The bundled model gateway also carries dictation, spoken answers, images and videos, so the keys of those providers stay in LiteLLM with the others. It passes these operations and no other: `/v1/audio/transcriptions`, `/v1/audio/speech`, `/v1/images/generations`, and `/v1/videos` to create a video, read its status and fetch its content.

## The models

Add one entry for each model to `model-list.yaml`, as in [the example](../../deploy/compose/models/model-list.example.yaml), and put its key where the other provider keys are. `model_name` is what the hub asks for.

## Point the hub at the gateway

Each kind has its own settings, all or none. The key is the value of `KUMONREN_MODEL_KEY`: the gateway takes no other. In Compose, with `models.yaml`, put them into `deploy/compose/.env`:

```sh
KUMONREN_TRANSCRIPTION_URL=http://model-gateway:4000/v1
KUMONREN_TRANSCRIPTION_KEY=${KUMONREN_MODEL_KEY}
KUMONREN_TRANSCRIPTION_MODEL=transcribe
KUMONREN_TRANSCRIPTION_PRICE=6000

KUMONREN_SPEECH_URL=http://model-gateway:4000/v1
KUMONREN_SPEECH_KEY=${KUMONREN_MODEL_KEY}
KUMONREN_SPEECH_MODEL=speak
KUMONREN_SPEECH_VOICE=alloy
KUMONREN_SPEECH_PRICE=15000000

KUMONREN_IMAGE_GENERATION_URL=http://model-gateway:4000/v1
KUMONREN_IMAGE_GENERATION_KEY=${KUMONREN_MODEL_KEY}
KUMONREN_IMAGE_GENERATION_MODEL=draw
KUMONREN_IMAGE_GENERATION_PRICE=40000

KUMONREN_VIDEO_GENERATION_URL=http://model-gateway:4000/v1
KUMONREN_VIDEO_GENERATION_KEY=${KUMONREN_MODEL_KEY}
KUMONREN_VIDEO_GENERATION_MODEL=film
KUMONREN_VIDEO_GENERATION_PRICE=400000
```

Prices are microdollars: per minute of dictation, per million characters read aloud, per image and per video. The numbers above are examples; take your provider's.

In Kubernetes, with `modelGateway.enabled`, add the same keys to the release Secret. The URL is `http://RELEASE-models:4000/v1`, with the name of your release, and each `_KEY` holds the same text as `KUMONREN_MODEL_KEY`.

LiteLLM reads the models and the gateway its routes at their start. In Compose, after a change of the list or of the settings, and after an upgrade to a release with new routes, make all three again:

```sh
docker compose --project-directory deploy/compose up --detach --force-recreate litellm model-gateway hub
```

In Kubernetes, restart the `RELEASE-models` Deployment after a change of the list and the hub after a change of its Secret. An upgrade of the chart restarts the gateway itself. See [voice providers](mattermost-calls.md#voice-providers) for calls.
