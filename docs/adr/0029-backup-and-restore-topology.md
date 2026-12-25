# ADR-0029: Backup and restore topology

Status: accepted 2026-12-20; amended after the recovery analysis and on 2026-12-21 (no longer tied to Oban and Ecto, [ADR-0044](0044-gleam-core-elixir-packages.md)). Closes review B09. [ADR-0052](0052-no-object-storage-yet.md) drops object storage: back up the disks of the agents instead.

## Context
Backup covered one database and bucket; nothing stopped a restore from resending effects or reviving revoked access.

## Decision
- The hub and its job queue share one database; Hindsight has its own in the same cluster.
- Back up both databases, the disks of the agents, Git bundles, configuration, deny journal.
- Backups hold wrapped keys only; `backup.retention` required.
- `kumonren restore` runs isolated, deny chain first, no live sends.
- Monthly drills measure RPO/RTO (15 min / 4 h).
- Rules: [§13](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/13-operations-and-recovery.md).

## Consequences
- WAL archiving required (`PF-DB-07`, `PO-BAK-01`).
