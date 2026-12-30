# Trace export

Trace export is off unless the hub has a destination. The hub exports ended
turns in the background; a receiver does not hold up an active turn.

## OpenTelemetry Collector

Set `KUMONREN_TRACES_URL` to the full OTLP/HTTP endpoint, for example
`http://collector:4318/v1/traces`. The hub sends JSON without authentication.
Questions, model answers, tool arguments and tool results are omitted unless
`KUMONREN_TRACES_TEXTS=on`. Turn that on only if the receiver may hold those
texts. Action logs are independent and use `KUMONREN_AUDIT_URL`, for example
`http://collector:4318/v1/logs`.

## Langfuse

In interactive personal `kumonren setup`, the Langfuse step defaults to skip.
**Cloud** uses `https://cloud.langfuse.com`; choose **custom** for another
region or a self-hosted origin. The terminal asks for both project keys anew
without echoing them. The hub sends one synthetic trace before sealing and
storing the keys and scheduling a restart. An unreachable receiver, a refusal,
or an invalid acknowledgement leaves the settings unchanged. Langfuse must
return HTTP 200 with a JSON acknowledgement: a successful OTLP reply without
rejected spans, or a Langfuse OTLP ingestion job with a default or custom Redis
prefix. A generic success page or a job from another queue is not an
acknowledgement.

An operator can instead set all of `KUMONREN_LANGFUSE_URL`,
`KUMONREN_LANGFUSE_PUBLIC_KEY` and `KUMONREN_LANGFUSE_SECRET_KEY` in the hub's
[installation settings](operator.md#commands-and-settings). Do not set them
on the engine, launcher or an agent. Do not configure both destinations in
the environment. Remove `KUMONREN_TRACES_URL` before enabling Langfuse in
setup; the hub will reject the request without sending a trace.

Pressing Enter in setup leaves existing settings alone. Type **disable** to
turn off Langfuse: the hub stores blank overrides for its origin and project
keys, including values inherited from the environment. This does not check
the old destination or change model and chat settings. To switch a personal
installation to a Collector, disable Langfuse and set `KUMONREN_TRACES_URL`.
A valid generic receiver set in the environment takes precedence over
Langfuse settings saved in the personal vault, without discarding other
saved settings. Until you disable Langfuse, removing the generic receiver
can reactivate the saved Langfuse destination.

Use the origin, not an ingestion path. The receiver must support OTLP/HTTP
JSON at `/api/public/otel/v1/traces` with Langfuse ingestion version `4` and
Basic authentication with the project keys. Self-hosted receivers need a
trusted HTTPS certificate for their host. Plain HTTP is only allowed for
`127.0.0.1` as reached by the hub, for isolated local testing.

Search the Langfuse project for the synthetic trace ID printed by setup.
HTTP acceptance does not confirm that a trace has been indexed. To check an
isolated receiver directly from the hub, use the authorized operation
`PUT /api/v1/setup/langfuse` in the [API contract](../openapi.json); HTTP 202
returns `trace_id` and the stored `revision`. To disable without a check,
use `DELETE /api/v1/setup/langfuse`; HTTP 202 returns only the `revision`.

Langfuse always receives metadata only, even if the generic text opt-in is
set. This can include identifiers, timings, model and tool names, token
counts and costs. Apply the receiver's access and retention controls
accordingly. This integration adds a destination to the hub exporter; it
does not load plugins or run code supplied by the receiver.
