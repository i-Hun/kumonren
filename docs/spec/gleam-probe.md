# Gleam probe: HTTP to a typed OTP actor

**Validated on 2026-12-20, Erlang target.** Wisp on Mist handled real loopback requests; one `gleam_otp` actor kept a counter across connections. The compiler rejected a missing actor branch (`Inexhaustive patterns`) and a string sent to the typed subject (`Type mismatch`). Bad JSON reached a runtime `Error` branch (`Result(Int, json.DecodeError)`); only `Ok` sent `Add`, so the total stayed at 3. Field types are checked; business range and unknown keys are not. No application FFI was needed.

Versions: Gleam 1.19.2, Erlang/OTP 28.5.0.10 (ERTS 16.4.0.9), rebar3 3.28.1; wisp 2.2.2, mist 6.0.3, gleam_otp 1.3.0, gleam_erlang 1.3.0, gleam_json 3.1.0, gleam_http 4.5.0, gleam_stdlib 1.3.2.

Limits: `Subject(Message)` checks Gleam callers only; actor `call` can panic on timeout (1,000 ms) or callee exit. Sequential single-VM check: no load, supervision, security, database or queue.

Candidates (docs review only): llm_wire 0.6.1, Relay 0.5.1 as MCP client (targets revision `2026-07-28`; verify each target's revision and transport), opengleametry 2.0.0, pog 4.1.0 and Squirrel 4.7.0 (no shared transaction with Ecto).

Journal handoff: commit `LISTEN` before the snapshot read after the last cursor, buffer hints, poll, deduplicate; reading first can miss a commit (order model: `SRD` missed none; `RSD` missed `RCSD`).
