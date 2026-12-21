# ADR-0003: Two deployment modes from one code base

Status: proposed 2026-12

## Context
Main target: Kubernetes, ~1,000 users; trials and development need one machine.

## Decision
- Cluster: `kumoren install` (preflight + umbrella Helm chart). Single node: `kumoren up` (`docker compose`) plus an all-in-one trial image.
- Same images, schema, migrations, API; only defaults and drivers differ: `SandboxDriver` (k8s pod / rootless Podman runner / none; hub never gets a Docker or Podman socket, [§12](../spec/12-installation.md)), `ObjectStore` (S3 / filesystem), secret source.
- PostgreSQL holds all coordination state in both modes. No SQLite, no single static binary.

## Consequences
- Single node: ~50–100 users; beyond that, move data to cluster mode.
