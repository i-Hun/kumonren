# ADR-0028: Workspace snapshots — two archives, one manifest, generations

Status: accepted 2026-12-20. Closes review B08. [ADR-0041](0041-launcher-and-volumes.md) proposes changes.

## Context
No persistent volume in v1; `home` and `work` are saved at different times.

## Decision
- `home` saved at turn end; `work` on sleep, save, job submit, reset.
- One manifest per increasing `generation` names both archives and `work_dirty`.
- Head moves only after both digests verify, with epoch check and CAS.
- Restore creates a new generation; only the hub reads originals and signs filtered views.
- Rules: [§6](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/06-hermes-lifecycle.md) §6.6.

## Consequences
- Unsaved `/work` changes can be lost on pod failure.
