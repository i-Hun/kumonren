# 18. Repositories and release boundaries

Decision: [ADR-0037](../adr/0037-repository-boundaries.md); components: [§3.2](03-components.md#32-full-provenance-table). The split adds no runtime service or fork.

## 18.3 Recommended split

|Repository|Owns|
|---|---|
|`kumoren`|spec, ADRs, Helm chart, Compose bundle, check CLI and catalogue, `compatibility.yaml`; no application code|
|`kumoren-hub`|Gleam/OTP hub, three APIs, SQL migrations, Oban workers, executors, registry, `Authorizer`|
|`kumoren-ui`|TypeScript SPA, generated client, browser tests|
|`kumoren-runtime`|Kumoren Engine; OCI images `kumoren-agent` (Engine OTP release), `kumoren-terminal`|
|`kumoren-mcp`|agentgateway config and policies, Gleam policy proxy, conformance suite|
|`kumoren-skills`|skill CLI (lint, pack, sign, publish), reference packages, eval harness|

- A split needs two of: different toolchain, consumer, cadence, trust set, or an existing contract.
- Skill registry, assignment, labels, eval records stay in the hub ([ADR-0016](../adr/0016-registry-in-hub-postgres.md)); no Skills Hub service.
- `kumoren-runtime` builds the sole Engine ([chapter 6](06-hermes-lifecycle.md)): no Python adapter, fork, plugins or self-update; skills are data.

### 18.3.2 `kumoren-hub` — control plane

- Only writer to PostgreSQL ([ADR-0004](../adr/0004-state-in-postgres.md)); owns Runtime API `/v1`, Gateway API `/internal/v1`, public `/api/v1` with OpenAPI, schemas `kumoren.dev/job/v1` and skill manifest. Executors stay hub modules ([ADR-0027](../adr/0027-job-checkpoint-join-one-database.md)).
- One owner of the PostgreSQL transaction boundary: the Elixir bridge of H16 opens one `Repo.transaction` per state change and runs parameterized domain SQL inside it; H10 Ecto SQL supplies only the connection, `Repo.transaction` and migrations. Domain changes, outbox and `Oban.insert` commit or roll back together.
- Queue boundary: [§4.11.4](04-planes-and-contracts.md#4114-oban-under-leadership). Workers decode `Dynamic` to `Result`; redelivery never restores a consumed `once`.
- Serves the UI bundle by default (`ui.serve: hub`); alternative: static container behind the same ingress host (`ui.serve: separate`).

### 18.3.3 `kumoren-ui` — browser SPA

- Nuxt SPA (`ssr: false`) per [§17.2](17-web-ui.md#172-building-blocks-and-provenance); only `/api/v1` and SSE, never Runtime, Gateway, model or MCP APIs; no tokens in `localStorage`.
- Workspace views are its screens: no extra repository or client ([§19.1](19-workspace.md#191-product-boundaries-and-provenance)).

### 18.3.5 `kumoren-mcp` — gateway integration, not MCP servers

No third-party MCP servers. The policy proxy is the sole `usage:reserve`/`usage:settle` caller; only it reaches the transport.

## 18.6 Data boundaries

- Only `kumoren-hub` writes PostgreSQL and S3; other repositories hold no schema.
- New persistent data goes through a hub API: registry via `/api/v1/registry/*` (UI, `kumoren-skills` CLI); gateway audit via `/internal/v1/audit:append`; quota reservations and settlements via `/internal/v1/usage:*` (Gleam policy proxy only).
- LiteLLM runs without a database; MCP gateway keeps only caches.

## 18.7 Contracts between repositories

- Every contract additive within its major; consumers tested against hub R and R−1.
- Schemas in `kumoren-hub/contracts/` (Runtime API `/v1` with `Kumoren-Protocol: 1.minor` in `kumoren-hub/contracts/runtime/`; Gateway API `/internal/v1` in `kumoren-hub/contracts/gateway/`); a copied schema fails consumer CI.
- Order: contract change behind a `features` flag, consumers, then a matrix row.
- Skill package `formatVersion` integer; hub accepts current and previous.
- Chart values: deprecated keys warn one release, then fail preflight; CI renders old values files.

### 18.7.1 The N/N−1 rule

- Hub R serves runtime, gateways, UI, CLI at R and R−1. Consumers use R features only when advertised in `features` (runtime) or `GET /api/v1/meta` → `features` (UI, CLI).
- No v1 removal; deprecation via `Deprecation`; `Sunset` only for ADR-approved retirement. v1 runs alongside v2 for R and R+1 (notice in R), retiring no earlier than R+2 and only after supported clients migrated. Other versioned wire contracts: notice in R, new major by ADR no earlier than R+2.
- Upgrade: hub, gateways, UI, runtime; roll back in reverse.
- R is a distribution release; missing R−1 slots follow [§16.4.1](16-acceptance-and-release.md#1641-versioning), including the first patch; `1.0.0` adds synthetic R+1 skew and `rollback_to: none` (private fixture is not a production rollback target).

## 18.8 Independent release, rollback and the release train

- Repositories tag semver, sign artefacts with cosign.
- Distribution `1.N.0` every four weeks; patches `1.N.p` in between. Each release pins one version per component; a component boards only after the train-candidate job passes.
- Faster component releases reach operators only via a distribution patch; a security fix yields a distribution patch within the train window, changing only that pin.
- Pilot cutover uses the rehearsed distribution; no component changes during freeze.

### 18.8.3 Compatibility matrix

- `compatibility.yaml` in `kumoren` maps distribution to component versions, upstream ranges, protocol versions, `rollback_to`.
- `rollback_to` is binding: apply the [§13.4](13-operations-and-recovery.md#134-rollback) barrier; verify retained formats and new writes against target readers before changing pins. Write a new snapshot on R, roll runtime back to R−1, wake from that exact generation; verify both digests and filtered recovery. If R writes a format R−1 cannot read, reject reversal before touching pods. Unknown or incompatible evidence → `rollback_to: none`.
- R−1 refuses newer snapshots with `snapshot_format_unsupported`; migrations are expand/contract. Runtime rollback drains or checkpoints turns before new wakes use the old image.

## 18.9 CI per repository

- All: licence, SBOM and secret scans; signed tags.
- `kumoren`: link and name checks, chart lint per matrix row; tag: full install with fake model and IdP, postflight green.
- `kumoren-hub`: atomic enqueue/rollback, domain fencing, Ecto SQL migration up/down, oasdiff, replay of recorded runtime and gateway R−1 traffic, Dialyzer.
- `kumoren-ui`: Playwright against hub R and R−1 ([§17.11](17-web-ui.md#1711-testing): diff, 500 rows, 5,000 log lines, reconnect without re-sending an approval).
- `kumoren-runtime`: contracts against hub R and R−1; snapshot round-trip with R−1 reader; filtered restore; cache-loss replay.
- `kumoren-mcp`: conformance per agentgateway version and hub R/R−1; LiteLLM MIT core only.
- `kumoren-skills`: sign and publish every reference package to hub R and R−1.
- Nightly: hub R with R−1 peers, alone and together; R consumers against R−1 hub, new features off; an injected previous-gateway-only incompatibility must fail the train. Red blocks the train, not component merges.

## 18.10 Licences

Apache-2.0 with DCO; policy [§3.5](03-components.md#35-licence-policy-and-supply-chain). Distribution also checks transitives, base layers, tools, model files, offline media; unknown or disallowed material blocks shipment until resolved under §3.5.

## 18.11 When the split is wrong

Merge back if, for two consecutive trains, over a third of features need simultaneous hub and UI merges, R−1 code costs more review than features, or `kumoren-mcp`/`kumoren-skills` change less than once per train.

## 18.12 Repository bootstrap order

1. `kumoren`. 2. `kumoren-hub`, `contracts/` first. 3. `kumoren-runtime`, `kumoren-ui` against pinned contracts. 4. `kumoren-mcp` after the Gateway API ([§4.8](04-planes-and-contracts.md#48-gateway-api-and-turn-token)). 5. `kumoren-skills` after the registry API. 6. `1.0.0` pins all five.

Old readers suppress or refuse unknown variants, never treat a card as a job or grant by default; activation waits until all enforcing peers support the fences. Rollback keeps holds, receipts, original keys and the independent denial head. Product increments: [§16.2.1](16-acceptance-and-release.md#1621-build-order-compare-two-atlas-runs).

## 18.13 Acceptance

- Each README states scope, data, contracts; only the hub has a schema.
- oasdiff blocks breaking OpenAPI; UI regeneration diff-free.
- R−1 runtime and gateways pass nightly against hub R.
- `compatibility.yaml` validates against its schema; every distribution release sets `rollback_to`.
- Staging rollback drill of UI, runtime, gateway, hub (within `rollback_to`): running turns finish or pause at a checkpoint; no lost approval.
- Skill CLI publishes a reference package to hub R and R−1.
- No Skills Hub deployment; no Nuxt UI Pro, Oban Pro or LiteLLM `enterprise/`; no fork; UI served same-origin.
