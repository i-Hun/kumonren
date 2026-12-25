# ADR-0002: Gleam on BEAM/OTP for the hub and Kumonren Engine

Status: accepted 2026-12-20.

## Context
A missed case in turn, grant or checkpoint logic must fail the build; connections and mailboxes need supervision.

## Decision
- Gleam on BEAM/OTP from v1 for the backend and the sole engine ([ADR-0014](0014-kumonren-engine.md)): custom types, exhaustive matches, `Result`; wire and FFI values decoded at the boundary.
- `gleam_otp` supervision; restarted processes rebuild from fenced hub records.
- Engine has no hub database privilege. Pinned images, no hot upgrades.
- Decisions are made in Gleam. Packages may be in Elixir ([ADR-0044](0044-gleam-core-elixir-packages.md)).

## Alternatives
Restored from the version before `5d6d9df` was trimmed.
- **All Elixir:** easier library integration, but domain transitions lose the compile-time checks. With agents writing code, a missed case should fail the build, not surface in a failover.
- **Own queue or protocol code to avoid FFI:** their failure modes become our responsibility. Do it only where a trial shows that it pays.

## Consequences
- A smaller ecosystem costs more in learning and integration.
- Types prove neither commits nor exactly-once effects: runtime checks stay; FFI needs decoder and packaging tests.
