# Gleam probe: HTTP to a typed OTP actor

**Validated 2026-12-20, Erlang target.** Wisp on Mist (loopback); one `gleam_otp` actor kept a counter across connections. Compiler rejected a missing actor branch (`Inexhaustive patterns`) and a string to the typed subject (`Type mismatch`). Bad JSON hit a runtime `Error` branch (`Result(Int, json.DecodeError)`); only `Ok` sent `Add`, total stayed 3. Checks field types, not range or unknown keys. No application FFI.

Versions: Gleam 1.19.2, Erlang/OTP 28.5.0.10 (ERTS 16.4.0.9), rebar3 3.28.1; wisp 2.2.2, mist 6.0.3, gleam_otp 1.3.0, gleam_erlang 1.3.0, gleam_json 3.1.0, gleam_http 4.5.0, gleam_stdlib 1.3.2.

Limits: `Subject(Message)` checks Gleam callers only; actor `call` can panic on timeout (1,000 ms) or callee exit. Sequential, one VM; untested load, supervision, security, database, queue.

Candidates (docs only): llm_wire 0.6.1, Relay 0.5.1 MCP client (revision `2026-07-28`; verify each target's revision, transport), opengleametry 2.0.0, pog 4.1.0, Squirrel 4.7.0 (no shared transaction with Ecto).

Journal handoff: commit `LISTEN` before reading the snapshot after the last cursor; buffer hints, poll, deduplicate. Reading first can miss commits (`SRD` missed none; `RSD` missed `RCSD`).
