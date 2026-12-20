# ADR-0002: Gleam on BEAM/OTP for the hub and Kumoren Engine

Status: accepted (20 December 2026). [ADR-0018](0018-hub-and-ui-elixir-liveview.md)
specifies the integration boundary; [ADR-0014](0014-agent-runtime-hermes-python.md)
specifies the engine.

## Context

A change to a turn, grant or checkpoint can affect dispatch, recovery and audit at
once. With agents writing code, a missed case should fail the build rather than
first surface during a failover. Connections, timers and per-agent mailboxes also
need isolation, bounded lifetimes and supervision.

## Decision

Use **Gleam targeting BEAM/OTP from v1** for the backend and the sole agent
engine. Model states and outcomes with custom types, exhaustive matches and
`Result`; run the compiler in CI before starting a release. Decode untrusted
wire and FFI values at the boundary. Static checking does not establish identity,
prove a database commit or guarantee an external effect happened only once.

Use `gleam_otp` for supervision and per-active-agent processes. A mailbox orders
turns; a restarted process rebuilds from fenced hub records, not process memory.
The engine runs separately in the agent pod, with no hub database privilege.
Ship pinned immutable images and roll them explicitly, without hot code upgrades.
The browser remains a separate Vue/Nuxt/Pinia SPA (ADR-0036).

Gleam owns decisions, not the database transaction (§11.7, ADR-0018). PO-GW-01 also
verifies the sole Gleam model policy proxy; a second policy path fails admission.
## Alternatives and consequences

- An all-Elixir application would simplify library integration but put domain
  transitions outside the chosen Gleam compile-time checks. Keep Elixir at the
  narrow library boundary rather than splitting domain ownership.
- Reimplementing mature queues, gateway protocols or identity libraries to avoid
  FFI would make their failure modes our responsibility. Pin dependencies and
  test decoders, exceptions and release packaging across the boundary instead.
- A smaller ecosystem increases onboarding and integration costs. The
  [Gleam probe](../spec/gleam-probe.md) demonstrates HTTP to a typed OTP actor:
  missing branches and a wrong message type fail compilation; invalid JSON still
  requires runtime handling. Measure the full backend separately over three days.
  Neither exercise is a language selection gate or a fallback to another engine.
