# ADR-0028: Workspace snapshots — two archives, one manifest, generations

Status: accepted (20 December 2026). Closes review B08.

## Context
Pods have no persistent volume in v1; `home` and `work` are saved at different times.

## Decision
- `home` saved at turn end; `work` on sleep, save, job submit and reset.
- One manifest per increasing `generation` names both archives and `work_dirty`.
- The head moves only after both digests verify, with epoch check and CAS.
- Restore creates a new generation; only the hub reads originals and signs filtered views.
- Rules: [chapter 6](../spec/06-hermes-lifecycle.md) §6.6.

## Consequences
- Unsaved `/work` changes can be lost on pod failure.
