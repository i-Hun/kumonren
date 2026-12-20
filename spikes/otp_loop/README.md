# One tool, two model steps, one surviving Hub

Start a dedicated local llama.cpp server (tested build 10499, 6d0549831, CPU).
Download the public weights once outside the checkout; no model API key.

```sh
cd "$HOME"
curl -fL -o atlas-qwen.gguf https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/91cad51170dc346986eccefdc2dd33a9da36ead9/qwen2.5-1.5b-instruct-q4_k_m.gguf
printf '%s  atlas-qwen.gguf\n' 6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e | sha256sum -c - &&
llama-server -m atlas-qwen.gguf --host 127.0.0.1 --port 18973 --alias local -c 2048 -np 1 -ngl 0 -t 6
```

From `spikes/otp_loop`, run `gleam test && gleam run` with Gleam 1.19.2
and OTP 28 (json and inets), or on Linux with Docker:

```sh
docker run --rm --network host -v "$PWD:/input:ro" alpine@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc sh -ec '
  apk add --no-cache -q gleam erlang erlang-dev rebar3
  mkdir /work && cd /work
  cp -R /input/src /input/test /input/*.toml .
  gleam format --check src test && gleam test && gleam run'
```

## Verdict: VALIDATED for a serial synthetic turn

Reports show Hub PID, Engine PID, reads and outcome. Guest gets no Engine.
After a real `READ atlas` generation the fault injection exits that Engine
before the read. The monitored DOWN becomes an error. A new unlinked worker
on the same gen_server asks again. Only the exact command reads the Hub's
fresh six-digit in-memory fixture. The assistant call and a user-role tool
observation go back to the model. The demo asserts exact `FINAL <code>`;
there is no fallback. Example: 752436, absent from the initial messages.

This tests a prompted text protocol, not native function calling or autonomous
tool selection. A second call fails rather than executing again. HTTP timeout
10 s; turn deadline 25 s kills the worker, not necessarily server inference.
The Hub serializes requests; queue wait can delay delivery of a timeout.
Trusted caller, membership and callbacks, not authentication or a sandbox.
The trace prints synthetic data only. No persistence, supervisor tree or
Hub failure recovery. Use separate nonblocking dispatch before load testing.
