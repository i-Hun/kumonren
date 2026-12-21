# 18. Repositories and release boundaries

Decision: [ADR-0037](../adr/0037-repository-boundaries.md). Runtime topology is fixed by [§4.2](04-planes-and-contracts.md#42-planes-and-trust-zones); this chapter fixes source and release topology. Components: [§3.2](03-components.md#32-full-provenance-table). The split adds no runtime service or fork.

## 18.3 Recommended split

| Repository | Owns |
|---|---|
| `kumoren` | spec, ADRs, Helm chart, Compose bundle, check CLI and catalogue, `compatibility.yaml`; no application code |
| `kumoren-hub` | Gleam/OTP hub, three APIs, SQL migrations, Oban workers, executors, registry, `Authorizer` |
| `kumoren-ui` | TypeScript SPA, generated client, browser tests |
| `kumoren-runtime` | Kumoren Engine, `agent` and `terminal` images |
| `kumoren-mcp` | agentgateway config and policies, Gleam policy proxy, conformance suite |
| `kumoren-skills` | skill CLI (lint, pack, sign, publish), reference packages, eval harness |

A split needs two of: different toolchain, consumer, cadence, trust set, or an existing contract.

- Skill registry, assignment, labels and eval records stay in the hub ([ADR-0016](../adr/0016-registry-in-hub-postgres.md)); there is no Skills Hub service.
- `kumoren-runtime` builds the sole Engine ([chapter 6](06-hermes-lifecycle.md)): no Python adapter, fork, plugins or self-update; skills are data.

### 18.3.2 `kumoren-hub` — control plane

- Only writer to PostgreSQL ([ADR-0004](../adr/0004-state-in-postgres.md)); owns Runtime API `/v1`, Gateway API `/internal/v1`, public `/api/v1` with OpenAPI, and schemas `kumoren.dev/job/v1` and skill manifest.
- Executors stay hub modules ([ADR-0027](../adr/0027-job-checkpoint-join-one-database.md)).
- The hub has one owner of the PostgreSQL transaction boundary: the Elixir bridge of H16 opens one `Repo.transaction` per state change and runs parameterized domain SQL inside it; H10 Ecto SQL supplies only the connection, `Repo.transaction` and migrations. Domain changes, outbox and `Oban.insert` commit or roll back together.
- Queue boundary: [§4.11.4](04-planes-and-contracts.md#4114-oban-under-leadership). Workers decode `Dynamic` to `Result`; redelivery never restores a consumed `once`.
- Serves the UI bundle by default (`ui.serve: hub`).

### 18.3.3 `kumoren-ui` — browser SPA

- Nuxt SPA (`ssr: false`; Vue 3, Pinia, Nuxt UI) built by UI maintainers ([§17.2](17-web-ui.md#172-building-blocks-and-provenance)).
- Uses only `/api/v1` and SSE; never Runtime, Gateway, model or MCP APIs; no tokens in `localStorage`.
- Workspace views are its screens: no extra repository or client ([§19.1](19-workspace.md#191-product-boundaries-and-provenance)).

### 18.3.5 `kumoren-mcp` — gateway integration, not MCP servers

- Holds no third-party MCP servers. The policy proxy is the sole `usage:reserve`/`usage:settle` caller; only it reaches the transport.

## 18.6 Data boundaries

- Only `kumoren-hub` writes PostgreSQL and S3; other repositories hold no schema.
- New persistent data goes through a hub API.
- LiteLLM runs without a database; the MCP gateway keeps only caches.

## 18.7 Contracts between repositories

- Every contract is additive within its major; consumers are tested against hub R and R−1.
- Schemas live in `kumoren-hub/contracts/`; a copied schema fails consumer CI.
- Order: contract change behind a `features` flag, consumers, then a matrix row.

### 18.7.1 The N/N−1 rule

- Hub R serves runtime, gateways, UI and CLI at R and R−1.
- Consumers use R features only when advertised in `features`.
- No v1 removal; v1 runs alongside v2 for R and R+1, retiring no earlier than R+2.
- Upgrade: hub, gateways, UI, runtime; roll back in reverse.
- R is a distribution release; missing R−1 slots follow [§16.4.1](16-acceptance-and-release.md#1641-versioning).

## 18.8 Independent release, rollback and the release train

- Repositories tag semver and sign artefacts with cosign.
- The distribution `1.N.0` releases every four weeks; patches `1.N.p` carry security fixes.
- Each release pins one version per component; a component boards only after the train-candidate job passes. Operators get faster component releases only through a distribution patch; a security fix is a patch changing only that pin.
- The pilot cutover uses the rehearsed distribution; no component changes during the freeze.

### 18.8.3 Compatibility matrix

- `compatibility.yaml` in `kumoren` maps distribution to component versions, upstream ranges, protocol versions and `rollback_to`.
- `rollback_to` is binding: prove target readers handle new snapshot formats first ([§13.4.1](13-operations-and-recovery.md)), else `rollback_to: none`.
- R−1 refuses newer snapshots with `snapshot_format_unsupported`; migrations are expand/contract. Roll back runtime by draining or checkpointing turns before new wakes use the old image.

## 18.9 CI per repository

- Each repository runs licence, SBOM and secret scans and signs tags.
- `kumoren` runs link and name checks plus a disposable install.
- The nightly train candidate tests R with R−1 peers; red blocks the train.

## 18.10 Licences

- All repositories are Apache-2.0 with DCO; [§3.5](03-components.md#35-licence-policy-and-supply-chain) is the licence policy.

## 18.11 When the split is wrong

- Merge back if, for two consecutive trains, over a third of features need simultaneous hub and UI merges, R−1 code costs more review than features, or `kumoren-mcp`/`kumoren-skills` change less than once per train.

## 18.12 Repository bootstrap order

1. `kumoren`.
2. `kumoren-hub`, `contracts/` first.
3. `kumoren-runtime` and `kumoren-ui` against pinned contracts.
4. `kumoren-mcp` after the Gateway API ([§4.8](04-planes-and-contracts.md#48-gateway-api-and-turn-token)).
5. `kumoren-skills` after the registry API.
6. `1.0.0` pins all five.

Old readers suppress or refuse unknown variants, never treat a card as a job or grant by default; activation waits until all enforcing peers support the fences.

Product increments follow [§16.2.1](16-acceptance-and-release.md#1621-build-order-compare-two-atlas-runs).

## 18.13 Acceptance

- Each README states scope, data and contracts; only the hub has a schema.
- oasdiff blocks breaking OpenAPI; UI regeneration is diff-free.
- R−1 runtime and gateways pass nightly against hub R.
- `rollback_to` is set and drilled per component without a lost approval.
- No Skills Hub deployment; no Nuxt UI Pro, Oban Pro or LiteLLM `enterprise/`; no fork; UI served same-origin.
