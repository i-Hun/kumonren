# ADR-0029: Backup and restore topology

Status: accepted (20 December 2026); amended after the recovery analysis. Closes review B09.

## Context
Backup covered one database and bucket, and nothing stopped a restore from resending effects or
reviving revoked access.

## Decision
- Hub and Oban share one database; Hindsight has its own in the same cluster.
- Back up both databases, object versions, Git bundles, configuration and the deny journal.
- Backups hold wrapped keys only; `backup.retention` is required.
- `kumoren restore` runs isolated, deny chain first, no live sends.
- Monthly drills measure RPO/RTO (15 min / 4 h).
- Only the hub is an S3 client.
- Rules: [chapter 13](../spec/13-operations-and-recovery.md).

## Consequences
- WAL archiving and versioning are required (`PF-DB-07`, `PF-S3-02`, `PO-BAK-01`).
