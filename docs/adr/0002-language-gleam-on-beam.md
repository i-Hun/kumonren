# ADR-0002: Hub language: Gleam on BEAM

Status: superseded. Earlier: proposed (December 2026); scope widened 20 December 2026.

Superseded by [ADR-0018](0018-hub-and-ui-elixir-liveview.md) (20 December 2026): the hub is written in Elixir.

## Context
The hub is a long-running, highly concurrent, stateful service: thousands of
sessions, streaming, schedules, policies. The project owner prefers Gleam. An
independent review (Google AI Mode, two threads) recommended Elixir and called
Gleam immature for a Kubernetes-native control plane. Facts checked on hex.pm in
December 2026: `wisp` 2.2.2, `mist` 6.0.3, `pog` 4.1.0, `squirrel` 4.7.0,
`gleam_otp` 1.3.0, `lustre` 5.8.0 exist and are maintained; there is no Gleam
Kubernetes client and no Gleam-native OpenTelemetry, OIDC or JWT library; the
Erlang ones (`opentelemetry` 1.7.0, `oidcc` 3.9.2, `jose` 1.11.13) are mature.

## Decision
Write the hub in **Gleam on BEAM**. Use Erlang libraries through FFI for OIDC,
JWT and OpenTelemetry, with typed wrappers and runtime decoders at the boundary.
The same language also covers the compute-plane runner (ADR-0013), the
installer/preflight (a mode of the hub image, ADR-0011) and the web UI (Lustre,
ADR-0010). Gleam is not used for the model and MCP gateways (off-the-shelf:
LiteLLM, agentgateway) or for the agent runtime in v1 (Hermes, ADR-0014).
Our own code is therefore Gleam plus a thin Python adapter; Go and TypeScript
are dropped.
Do not use BEAM hot code upgrades; deploy immutable images with rolling restarts.

Start with a two-week spike on the risky parts: waking an agent pod and
restoring its workspace snapshot, the turn lifecycle with checkpoints and job
continuation, leader election with a fencing epoch via `pog`. OIDC and OTel through Erlang
libraries get a smoke test only. If the spike fails, the hub is
written in Elixir with the same architecture.

## Rejected
- Elixir: the strongest alternative (Phoenix, Oban, mature libraries, same
  runtime). Not chosen by default because Gleam's static types fit the
  correctness-heavy core and the owner prefers it; it remains the fallback and
  can be mixed into the same release.
- Go: excellent cloud-native ecosystem, but no actor model; per-agent ordering
  becomes explicit locking.
- Python: same language as the runtime, but a poor fit for thousands of
  long-lived sessions and streaming next to agent work.

## Consequences
- Small hiring pool; hire BEAM/Elixir engineers and teach Gleam.
- FFI boundaries lose compile-time guarantees; contract tests required.
- Bus-factor risk of a small language core team is mitigated by the Elixir exit
  path on the same VM.
- Gleam everywhere was checked component by component (architecture,
  section 10): rewriting the model gateway or the MCP protocol layer in Gleam
  is a false economy for a small team; the runtime rewrite is deferred
  (ADR-0014).
