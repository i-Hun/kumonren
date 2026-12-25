# ADR-0090: Dictation goes to a transcription server of the company

Status: proposed 2026-12-25, together with its code. Needed by [#229](https://github.com/i-Hun/kumonren/issues/229). Refines [ADR-0042](0042-models-through-agentgateway-and-litellm.md) for audio.

## Context
A person speaks instead of typing. Their recording becomes text on a server that the company names, the recording is not kept, and its cost counts like any other request. Such a server is billed by the minute, not by tokens.

## Decision
- `POST /api/v1/dictation` takes a recording and gives its text. The person sends the message themselves. `GET /api/v1/me` says whether there is dictation.
- The hub sends it to the OpenAI-compatible `/audio/transcriptions` of `KUMONREN_TRANSCRIPTION_URL`, with its own key, not through agentgateway.
- One format: WAV with the plain header, 16 000 samples a second, mono, 16 bits, up to five minutes. Its length is its size, so the price is known before it is sent.
- The operator states a price per minute. The hub reserves it, sends once, settles it. It counts for the person and their teams and their limits, under a turn of its own, and the action log has `dictation.request`.
- Neither recording nor text is kept, so there is no replay: a repeated request is paid again.
- The journal of charges has no column for seconds: they are written as input tokens.
- Without an answer the price stays held, as for a model request.

## Alternatives
- **The formats of the browser (WebM, MP4).** Their length cannot be read without decoding, so the price would rest on what the server reports, and many report nothing. The web page turns its recording into WAV instead.
- **A price per request.** Five seconds and five minutes would cost the same.
- **Through agentgateway.** It checks the token of a turn and serves chat. An operator who has audio behind a gateway names its address here.

## Consequences
- The web page turns what it records into that WAV itself and puts the text after what is written. A browser records only on a page that came over `https` or from its own computer.
- A server that takes no WAV, or another interface, needs an adapter.
- Not tried on a real transcription server.
