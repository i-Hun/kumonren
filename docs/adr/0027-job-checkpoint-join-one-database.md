# ADR-0027: Job/checkpoint join, hub and job queue in one database

Status: accepted 2026-12-20; amended 2026-12-21 (no longer tied to Oban and Ecto, [ADR-0044](0044-gleam-core-elixir-packages.md)). Closes review B07.

## Context
Job results and paused checkpoints arrive in any order and may repeat; atomic writes need one database.

## Decision
- The schemas of the modules and of the job queue live in one PostgreSQL database; Hindsight keeps its own.
- A state change and the job it enqueues commit in one transaction.
- [§10.14](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/10-models-and-compute.md#1014-job--checkpoint-join-b07) is the sole join contract.
- `(subject, operation key)` unique, with a hash.

## Consequences
- One PITR restores both; late results are audited, not delivered.
