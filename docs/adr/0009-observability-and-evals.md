# ADR-0009: Observability and evals

Status: proposed (December 2026); amended 20 December 2026.

## Context
Operators need logs, traces, usage and quality gates without a bundled proprietary product.

## Decision
- JSON logs on stdout; audit as a separate append-only stream and table with digests, not payloads.
- OpenTelemetry traces and metrics; GenAI attribute mapping isolated; plain OTLP export.
- Per-user/agent usage in a `usage` table, not metric labels.
- Evals: per-skill datasets, deterministic checks then LLM-as-judge; regression gate on skill publish, model change and runtime upgrade; online feedback feeds a dataset review queue.

## Consequences
- No copyleft, source-available or paid observability dependency; no own trace store.
