# ADR-0027: Job/checkpoint join, hub and Oban in one database

Status: accepted (20 December 2026). Closes review B07.

## Context
Job results and paused checkpoints arrive in any order and may repeat; atomic writes need one database.

## Decision
- Schemas `hub` and `oban` share one PostgreSQL pool; Hindsight keeps its own.
- Domain SQL and `Oban.insert` commit in one transaction.
- [§10.14](../spec/10-models-and-compute.md#1014-job--checkpoint-join-b07) is the sole join contract.
- `(subject, operation key)` is unique with a hash.

## Consequences
- One PITR restores both; late results are audited, not delivered.
