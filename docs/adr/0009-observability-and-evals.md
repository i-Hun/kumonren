# ADR-0009: Observability and evals

Status: proposed (December 2026)
Amended 20 December 2026: no enterprise tier of our own ([ADR-0021](0021-fully-open-source.md)).

## Decision
- JSON logs on stdout; audit as a separate append-only stream and table with
  digests instead of raw payloads.
- OpenTelemetry traces and metrics everywhere; GenAI attribute mapping isolated
  because the conventions are not stable; plain OTLP export, no bundled
  LLM-observability product in the core.
- Per-user/agent usage in a `usage` table, not in metric labels.
- Evals: per-skill datasets in the bundle, deterministic checks then
  LLM-as-judge, regression gate on skill publish, model change and runtime
  upgrade; online feedback feeds a review queue for datasets.

## Rejected
- Bundling a specific observability product with a copyleft or source-available
  license, or requiring a paid extension for a mandatory feature.
- Building our own trace storage engine.
