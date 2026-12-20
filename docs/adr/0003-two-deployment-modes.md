# ADR-0003: Two deployment modes from one code base

Status: proposed (December 2026)

## Context
The main target is a Kubernetes cluster with ~1,000 users, but trials, small
teams and development need a single machine.

## Decision
- **Cluster mode:** `kumoren install` (preflight + umbrella Helm chart).
- **Single-node mode:** `kumoren up` (`docker compose`), plus an all-in-one
  image for quick trials.
- Same images, schema, migrations and API. Differences are operational defaults
  (telemetry, HA, upgrades) and drivers:
  `SandboxDriver` (k8s pod / rootless Podman runner / none;
  the hub never gets a Docker or Podman socket; use the restricted host runner of §12.9), `ObjectStore`
  (S3 / filesystem), secret source (Kubernetes / file or env).
- PostgreSQL in both modes. All coordination state (quotas, limits, schedules,
  locks) lives in PostgreSQL in both modes.

## Rejected
- SQLite for single-node: second SQL dialect and migration path, write-lock
  contention with tens of streaming users.
- "One static binary": the platform includes separate hub and engine BEAM
  releases plus third-party gateways; one command is the honest equivalent.

## Consequences
Single-node mode reaches ~50–100 users; above that, move the same data to the
cluster mode.
