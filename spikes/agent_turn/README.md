# One local agent turn

From `spikes/agent_turn` run `gleam test && gleam run` (Gleam 1.19.2,
Erlang target), or use Docker with network access for Alpine and Hex:

```sh
docker run --rm -v "$PWD:/input:ro" alpine@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc sh -ec '
  apk add --no-cache -q gleam erlang erlang-dev rebar3
  mkdir /work && cd /work
  cp -R /input/src /input/test /input/*.toml .
  gleam format --check src test && gleam test && gleam run'
```

## Verdict: VALIDATED for in-process composition only

The same release question returns Friday from a dictionary and Monday from a
list with different fixture data. Both use unique (project, topic) keys.
The Hub checks a trusted synthetic membership before invoking the Engine.
The opaque turn exposes only a lookup bound to that question. A foreign project
returns Forbidden without either callback; an absent fact returns Missing.

The Engine formats a fact deterministically. No LLM, Hindsight, persistence,
authentication, network protocol or process isolation is exercised. The typed
boundary is not a security sandbox.
