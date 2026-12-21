# Stack canon

21 December 2026. Product stack: [chapter 3](spec/03-components.md), [chapter 11](spec/11-company-infrastructure.md),
[§17.2](spec/17-web-ui.md#172-building-blocks-and-provenance). Here: what is **pinned and built** in
`prototypes/delegation-handoff/` ([VERSIONS.md](../prototypes/delegation-handoff/VERSIONS.md)).

## 1. What is built and pinned

- Gleam, `target = "erlang"`, no JavaScript (`prototypes/delegation-handoff/gleam.toml`, [AGENTS.md](../AGENTS.md)).
- `gleam_stdlib` 1.3.2, `gleeunit` 1.11.0, no transitive packages (`prototypes/delegation-handoff/manifest.toml`); declares Gleam `>= 1.14.0`.
- Container `alpine@sha256:694479…f78bc` (Alpine 3.25.0; `prototypes/delegation-handoff/run.sh:12`).
- Measured: Gleam 1.19.2, Erlang/OTP 28 (`erlang28-28.5.0.10-r0`), rebar3 3.28.1.
- `postgresql`/`postgresql-client` (Alpine 3.25), temporary in-container cluster (`run.sh:14`, `:20–25`).

Caveats (each a separate `type: deps` card): unpinned `apk add` lets an Alpine patch change the
toolchain (pin or own image); OTP 28 vs upstream 29.2, Alpine 3.25 lacks `erlang29`.

## 2. What the specification targets (not built here)

- Hub, Kumoren Engine: Gleam/OTP from v1 ([ADR-0002](adr/0002-language-gleam-on-beam.md), [ADR-0014](adr/0014-agent-runtime-hermes-python.md)). Built: slice only.
- State, queue, jobs: one PostgreSQL 16+ database, schemas `hub`/`oban`, Oban OSS, Elixir-owned transaction ([§11.7](spec/11-company-infrastructure.md#117-postgresql), [§13.6.2](spec/13-operations-and-recovery.md#1362-hub-and-oban-in-one-database), [ADR-0004](adr/0004-state-in-postgres.md), [ADR-0027](adr/0027-job-checkpoint-join-one-database.md)). Built: PostgreSQL only.
- Memory: Hindsight in a **separate** database with `pgvector` ([ADR-0020](adr/0020-memory-layer.md)). Not built.
- Web UI: Vue 3.5, Nuxt 4.7 (`ssr: false`), Pinia 4.1, Nuxt UI 4.13 on Reka UI, SSE, openapi-typescript, markdown-it, DOMPurify ([ADR-0036](adr/0036-web-ui-vue-nuxt-pinia.md)). Not built.
- Install: Helm, no operator ([ADR-0011](adr/0011-install-helm-without-operator.md)); Kubernetes or one machine ([ADR-0003](adr/0003-two-deployment-modes.md)). Not built.

Spec versions pin only when built.

## 3. Rules

- `manifest.toml` pins what is built; check package APIs, never from memory.
- Bumps: own `type: deps` card, `./prototypes/delegation-handoff/run.sh test` before/after, no code.
- Version passes go to VERSIONS.md with sources; CVE/advisory checks marked not done.
