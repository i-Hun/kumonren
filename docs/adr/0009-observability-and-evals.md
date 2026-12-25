# ADR-0009: Observability and evals

Status: proposed 2026-12; amended 2026-12-24.

## Context
Operators need logs, traces, usage and quality gates without a proprietary product.

## Decision
- JSON logs on stdout; audit as separate append-only stream and table with digests, not payloads.
- OpenTelemetry traces; GenAI attribute mapping isolated; plain OTLP export.
- Metrics: hub, engine and launcher serve the Prometheus text format on a port of their own, which only the cluster reaches. The chart ships [alert rules](../../deploy/helm/kumonren/alerts.yaml) and no monitoring stack.
- Per-user/agent usage in a `usage` table, not metric labels.
- Evals: per-skill datasets, deterministic checks then LLM-as-judge; regression gate on skill publish, model change, runtime upgrade; online feedback feeds a dataset review queue.

## Consequences
- No copyleft, source-available or paid observability dependency; no own trace store.
