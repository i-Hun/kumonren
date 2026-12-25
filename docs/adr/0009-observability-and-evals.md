# ADR-0009: Observability and evals

Status: accepted 2026-12-24 for the journal, usage, traces ([#230](https://github.com/i-Hun/kumonren/issues/230)) and metrics ([#302](https://github.com/i-Hun/kumonren/issues/302)). JSON logs and evals stay proposed. First version 2026-12.

## Context
Operators need logs, traces, usage and quality gates without a proprietary product. Most companies already run a tracing system, and turns should appear there.

## Decision
- The audit journal is an append-only stream of its own, with digests and no payloads.
- Usage per person and agent is in the `usage` tables, not in metric labels.
- **Traces.** The hub sends one trace for each turn that has ended, as OTLP over HTTP in JSON, to `KUMONREN_TRACES_URL` (Helm `hub.traces`). Without the address nothing is sent. A collector in between adds credentials, sampling or another protocol.
  - **What.** A span for the turn, and under it one for each model request and tool call: time, outcome, and for models tokens and cost in microdollars. Names follow the OpenTelemetry conventions for generative AI, and one file, `hub/traces/otlp.gleam`, holds them. What they lack is under `kumonren.*`.
  - **From records.** The exporter reads the journal and the history after the turn ended. No step of a turn calls it or waits for it, so a slow or missing receiver costs a turn nothing.
  - **No texts.** Questions, answers, arguments and results are sent only with `KUMONREN_TRACES_TEXTS=on`, each cut to 8192 characters. System prompts, reasoning and private drafts are never sent, so a reply of the model is sent only if the person could read it as it came. The model writes the name of a tool, so a call that never started is named `other`. The name of a session is sent as a digest, because the local user writes it.
  - **Delivery.** `audit.turn_export` leases a turn for a minute to one hub. A turn that was not taken, also because of a wrong address or credential, comes back for up to an hour after its end; then its trace is lost, the records are not. Only 400 and 413, which are about the trace itself, and records that make no trace end it at once, with an error in the log. Ids are digests of the turn id, so a trace sent twice has the same spans. A request whose price is unknown holds the trace for up to five minutes.
- Metrics: hub, engine and launcher serve the Prometheus text format on a port of their own, which only the cluster reaches. The chart ships [alert rules](../../deploy/helm/kumonren/alerts.yaml) and no monitoring stack.
- *Proposed:* JSON logs on stdout.
- *Proposed:* evals with datasets per skill, deterministic checks, then a model as judge; a gate on skill publish, model change and runtime upgrade; feedback feeds a review queue.

## Alternatives
- **The OpenTelemetry SDK for Erlang.** It makes spans while the work runs and keeps them in memory. A turn passes through two services and may change its engine, so a crash would lose or split its trace. The records already have every fact.
- **Export from the engine.** It has no costs, and it runs next to what the model does.
- **Protobuf or gRPC.** Receivers of OTLP over HTTP take JSON too, and a hub sends few spans.
- **Traces of agentgateway only.** It sees requests, not turns, outcomes or our prices.

## Consequences
- No copyleft, source-available or paid dependency, and no trace store of our own.
- A trace appears seconds after the turn ends, never while it runs.
- With texts on, the receiver holds conversations of people. Its access and retention are then the operator's duty.
- Turns that ended more than an hour before the export was switched on are not sent.
