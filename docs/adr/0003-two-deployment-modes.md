# ADR-0003: Two deployment modes from one code base

Status: accepted 2026-12-23, proposed 2026-12. Not built yet: `kumonren install`, `kumonren up`. [ADR-0041](0041-launcher-and-volumes.md) changes it. [ADR-0052](0052-no-object-storage-yet.md) dropped `ObjectStore`, [ADR-0071](0071-large-bytes-in-s3.md) brings a bucket back.

## Context
Main target: Kubernetes, ~1,000 users; trials and development need one machine.

## Decision
- Cluster: `kumonren install` (preflight + umbrella Helm chart). Single node: `kumonren up` (`docker compose`).
- Same images, schema, migrations, API; only defaults and drivers differ: `SandboxDriver` (k8s pod / rootless Podman runner / none; hub never gets a Docker or Podman socket, [§12](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/12-installation.md)), secret source.
- PostgreSQL holds all coordination state in both modes. No SQLite, no single static binary.

## Consequences
- Single node: ~50–100 users; beyond that, move data to cluster mode.
