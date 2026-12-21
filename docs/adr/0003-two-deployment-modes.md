# ADR-0003: Two deployment modes from one code base

Status: proposed (December 2026)

## Context
The main target is Kubernetes with ~1,000 users; trials, small teams and development need one machine.

## Decision
- Cluster: `kumoren install` (preflight + umbrella Helm chart). Single node: `kumoren up` (`docker compose`) plus an all-in-one trial image.
- Same images, schema, migrations and API. Differences are operational defaults and drivers: `SandboxDriver` (k8s pod / rootless Podman runner / none; the hub never gets a Docker or Podman socket, see [§12](../spec/12-installation.md)), `ObjectStore` (S3 / filesystem), secret source.
- PostgreSQL in both modes holds all coordination state. No SQLite, no single static binary.

## Consequences
- Single-node reaches ~50–100 users; above that, move the data to cluster mode.
