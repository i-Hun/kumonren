# Stack canon

Status: facts as of 21 December 2026. The product stack is specified in
[chapter 3](spec/03-components.md) (provenance table) and [chapter 11](spec/11-company-infrastructure.md);
the UI stack is in [§17.2](spec/17-web-ui.md#172-building-blocks-and-provenance). This file
records what is **actually pinned and built** in `prototypes/delegation-handoff/`, and where it is behind the spec.
The measured version pass with sources is [prototypes/delegation-handoff/VERSIONS.md](../prototypes/delegation-handoff/VERSIONS.md).

## 1. What is built and pinned

| Piece | Value | Evidence |
|---|---|---|
| Language / target | Gleam, `target = "erlang"`; no JavaScript target in the slice | `prototypes/delegation-handoff/gleam.toml`; [AGENTS.md](../AGENTS.md) "Target is `erlang`" |
| Gleam packages | `gleam_stdlib` 1.3.2, `gleeunit` 1.11.0; no transitive packages | `prototypes/delegation-handoff/manifest.toml`; [VERSIONS.md](../prototypes/delegation-handoff/VERSIONS.md) |
| Runtime declared | Gleam `>= 1.14.0` required by `gleam_stdlib` 1.3.2 | [VERSIONS.md](../prototypes/delegation-handoff/VERSIONS.md) |
| Build container | `alpine@sha256:694479…f78bc` (Alpine 3.25.0), pinned by digest in `prototypes/delegation-handoff/run.sh:12` | `prototypes/delegation-handoff/run.sh` |
| Toolchain measured in the container | Gleam 1.19.2, Erlang/OTP 28 (`erlang28-28.5.0.10-r0`), rebar3 3.28.1 | [VERSIONS.md](../prototypes/delegation-handoff/VERSIONS.md) |
| Database | `postgresql` / `postgresql-client` from Alpine 3.25 repositories, temporary cluster inside the container; no host PostgreSQL | `prototypes/delegation-handoff/run.sh:14`, `:20–25`; [prototypes/delegation-handoff/README.md](../prototypes/delegation-handoff/README.md) |

Two caveats recorded in [VERSIONS.md](../prototypes/delegation-handoff/VERSIONS.md):

- The image is pinned by digest, but `apk add` is not pinned to versions, so a patch release
  inside Alpine 3.25 can change the toolchain without a commit. Pinning apk versions or
  building an own image is a separate `type: deps` card.
- Erlang/OTP in the container is 28 while upstream latest is 29.2; Alpine 3.25 repositories
  contain no `erlang29` package, so the move requires another base image (separate
  `type: deps` card, not a code change).

## 2. What the specification targets (not built here)

| Area | Contract | Built in `prototypes/delegation-handoff/`? |
|---|---|---|
| Hub and Kumoren Engine | Gleam on BEAM/OTP from v1 ([spec index](spec/README.md), [ADR-0002](adr/0002-language-gleam-on-beam.md), [ADR-0014](adr/0014-agent-runtime-hermes-python.md)) | No — only the synthetic slice |
| State, queue, jobs | One PostgreSQL 16+ database with schemas `hub` and `oban`, Oban OSS for durable jobs, Elixir-owned transaction ([§11.7](spec/11-company-infrastructure.md#117-postgresql), [§13.6.2](spec/13-operations-and-recovery.md#1362-hub-and-oban-in-one-database), [ADR-0004](adr/0004-state-in-postgres.md), [ADR-0027](adr/0027-job-checkpoint-join-one-database.md)) | PostgreSQL only; no Oban, no schemas, no RLS |
| Memory | Hindsight in a **separate** database with `pgvector` ([§11.7](spec/11-company-infrastructure.md#117-postgresql), [ADR-0020](adr/0020-memory-layer.md)) | No |
| Web UI | Vue 3.5, Nuxt 4.7 (`ssr: false`), Pinia 4.1, Nuxt UI 4.13 on Reka UI, SSE, openapi-typescript, markdown-it, DOMPurify; versions and licences in [§17.2](spec/17-web-ui.md#172-building-blocks-and-provenance), decision [ADR-0036](adr/0036-web-ui-vue-nuxt-pinia.md) | No UI code in this repository |
| Install and runtime | Helm without an operator ([ADR-0011](adr/0011-install-helm-without-operator.md)), Kubernetes or one machine ([ADR-0003](adr/0003-two-deployment-modes.md)); [chapters 12–13](spec/README.md) | No |

The specification's versions in [§17.2](spec/17-web-ui.md#172-building-blocks-and-provenance) and
[§3](spec/03-components.md) are "version at writing", not a lockfile; the product pins them
when those components exist.

## 3. Rules

- `manifest.toml` pins what is actually built; the package API and version must be checked
  before use, nothing is invented from memory ([AGENTS.md](../AGENTS.md)).
- Version bumps are separate cards (`type: deps`) with a before/after `./prototypes/delegation-handoff/run.sh test`
  run; code and bump are not mixed in one change ([AGENTS.md](../AGENTS.md)).
- Target stays `erlang`; JavaScript FFI or other targets are not mixed into `prototypes/delegation-handoff/`
  ([AGENTS.md](../AGENTS.md)).
- A version pass is recorded in [prototypes/delegation-handoff/VERSIONS.md](../prototypes/delegation-handoff/VERSIONS.md) with the source
  of each upstream number; CVE and transitive advisory checks are listed there as not done.
