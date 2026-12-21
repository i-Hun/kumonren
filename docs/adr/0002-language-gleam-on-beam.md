# ADR-0002: Gleam on BEAM/OTP for the hub and Kumoren Engine

Status: accepted (20 December 2026).

## Context
One change to a turn, grant or checkpoint touches dispatch, recovery and audit; a missed case should fail the build. Connections and mailboxes need supervision.

## Decision
- Gleam on BEAM/OTP from v1 for the backend and the sole engine ([ADR-0014](0014-agent-runtime-hermes-python.md)): custom types, exhaustive matches, `Result`; decode wire and FFI values at the boundary.
- `gleam_otp` supervision; restarted processes rebuild from fenced hub records.
- The engine has no hub database privilege. Pinned images, no hot upgrades.
- Gleam owns decisions, not the transaction ([ADR-0018](0018-hub-and-ui-elixir-liveview.md)); Elixir only at the library boundary.

## Consequences
- Types prove neither commits nor exactly-once effects; runtime checks stay.
- FFI needs decoder and packaging tests.
