# Stack canon

Status: 21 December 2026. Product stack: [chapter 3](spec/03-components.md),
[chapter 11](spec/11-company-infrastructure.md), UI [§17.2](spec/17-web-ui.md#172-building-blocks-and-provenance).
Here: what is **actually pinned and built** in `prototypes/delegation-handoff/`, and its lag.
Measured versions: [VERSIONS.md](../prototypes/delegation-handoff/VERSIONS.md).

## 1. What is built and pinned

| Piece | Value | Evidence |
|---|---|---|
| Language / target | Gleam, `target = "erlang"`; no JavaScript target | `prototypes/delegation-handoff/gleam.toml`; [AGENTS.md](../AGENTS.md) |
| Gleam packages | `gleam_stdlib` 1.3.2, `gleeunit` 1.11.0; no transitive packages | `prototypes/delegation-handoff/manifest.toml`; VERSIONS.md |
| Runtime declared | Gleam `>= 1.14.0` (for `gleam_stdlib` 1.3.2) | VERSIONS.md |
| Build container | `alpine@sha256:694479…f78bc` (Alpine 3.25.0), digest-pinned | `prototypes/delegation-handoff/run.sh:12` |
| Toolchain measured | Gleam 1.19.2, Erlang/OTP 28 (`erlang28-28.5.0.10-r0`), rebar3 3.28.1 | VERSIONS.md |
| Database | `postgresql` / `postgresql-client` from Alpine 3.25, temporary in-container cluster; no host PostgreSQL | `run.sh:14`, `:20–25`; [README](../prototypes/delegation-handoff/README.md) |

Caveats:

- `apk add` is unpinned: an Alpine 3.25 patch can change the toolchain without a commit. Pin
  apk versions or build an own image in a separate `type: deps` card.
- Erlang/OTP 28 vs upstream 29.2; Alpine 3.25 lacks `erlang29`, so moving needs another base
  image (separate `type: deps` card).

## 2. What the specification targets (not built here)

| Area | Contract | Built here? |
|---|---|---|
| Hub and Kumoren Engine | Gleam/OTP from v1 ([spec index](spec/README.md), [ADR-0002](adr/0002-language-gleam-on-beam.md), [ADR-0014](adr/0014-agent-runtime-hermes-python.md)) | No — synthetic slice only |
| State, queue, jobs | One PostgreSQL 16+ database: schemas `hub` and `oban`, Oban OSS, Elixir-owned transaction ([§11.7](spec/11-company-infrastructure.md#117-postgresql), [§13.6.2](spec/13-operations-and-recovery.md#1362-hub-and-oban-in-one-database), [ADR-0004](adr/0004-state-in-postgres.md), [ADR-0027](adr/0027-job-checkpoint-join-one-database.md)) | PostgreSQL only; no Oban, schemas, RLS |
| Memory | Hindsight in a **separate** database with `pgvector` (§11.7, [ADR-0020](adr/0020-memory-layer.md)) | No |
| Web UI | Vue 3.5, Nuxt 4.7 (`ssr: false`), Pinia 4.1, Nuxt UI 4.13 on Reka UI, SSE, openapi-typescript, markdown-it, DOMPurify; licences §17.2, [ADR-0036](adr/0036-web-ui-vue-nuxt-pinia.md) | No UI code |
| Install and runtime | Helm without an operator ([ADR-0011](adr/0011-install-helm-without-operator.md)), Kubernetes or one machine ([ADR-0003](adr/0003-two-deployment-modes.md)); [chapters 12–13](spec/README.md) | No |

Spec versions (§17.2, chapter 3) are "version at writing", not a lockfile; pinned when built.

## 3. Rules

- `manifest.toml` pins what is built; check package API and version, never from memory.
- Version bumps: separate `type: deps` cards, before/after
  `./prototypes/delegation-handoff/run.sh test`; never mixed with code.
- Target stays `erlang`; no JavaScript FFI or other targets in `prototypes/delegation-handoff/`.
- Each version pass goes to VERSIONS.md with each upstream number's source; CVE and transitive
  advisory checks are listed there as not done.
