# ADR-0052: No object storage until something needs it

Status: superseded by [ADR-0071](0071-large-bytes-in-s3.md) 2026-12-24, accepted by the owner 2026-12-23. Amends [ADR-0003](0003-two-deployment-modes.md), [ADR-0004](0004-state-in-postgres.md), [ADR-0021](0021-fully-open-source.md), [ADR-0029](0029-backup-and-restore-topology.md) and [ADR-0032](0032-install-checks-split-oidc-default.md).

## Context
These decisions ask for an S3 store with versions at installation. Its main user was the two archives of a workspace. [ADR-0041](0041-launcher-and-volumes.md) replaced them with a disk per agent. No code, chart or Compose file uses object storage: what the hub keeps is in PostgreSQL.

## Decision
- An installation needs PostgreSQL and disks for sandboxes, no object storage. The check `PF-S3-02` and the driver `ObjectStore` are dropped.
- A backup of Kumonren includes the disks of the agents in place of object versions ([ADR-0029](0029-backup-and-restore-topology.md)).
- The first feature that needs object storage brings it back with a decision of its own.

## Alternatives
- **Keep the requirement for later.** Nothing to change when large files come, but every installation would run and back up a store that holds nothing.
- **Bundle a store now.** One more service to update and secure, without a user.

## Consequences
- Where the WAL archive of PostgreSQL goes is the choice of the operator. It may be S3, but Kumonren does not talk to it.
- Large files would make PostgreSQL and its backups grow. Attachments of people and results of [compute jobs](0013-control-and-compute-planes.md) are the first candidates to decide again.
- A copy of the disks and a copy of the database are not from the same moment. The tested restore ([#72](https://github.com/i-Hun/kumonren/issues/72)) has to say what happens then. Disks have no backup yet. *2026-12-24: they do, and it says so: [Backup](../BACKUP.md).*
