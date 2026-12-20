# ADR-0037: Repository boundaries, N/N−1 contracts and a release train

> Post-probe amendment to `5d6d9df`: §18 owns skew tests; §16.2.1, not repository creation, orders implementation. A restore cannot bypass §13 quarantine.

Status: accepted (20 December 2026)

Closes no review blocker directly. It implements the owner decisions of 20 December 2026: the UI
becomes a separate SPA, and the code is split into several repositories instead of a monolith. It
supports review B12 (installation) through the compatibility matrix. Builds on
[ADR-0036](0036-web-ui-vue-nuxt-pinia.md), which superseded the UI part of
[ADR-0018](0018-hub-and-ui-elixir-liveview.md). The hub-language part of ADR-0018 is accepted.

## Context

The hub, engine, SPA, gateway policies, skills and packaging have different release and
review boundaries. The UI is a separate Vue/Nuxt/Pinia application. The hub and Kumoren
Engine share Gleam/OTP but run in different trust domains, with a versioned API between them.

Two facts already force version skew, whatever the repository layout. Agent pods sleep and wake
with the image they were built with, so a new hub always meets old runtimes. Operators also upgrade
gateways and the hub in separate steps. The specification already defines versioned contracts for
these boundaries: Runtime API `/v1`, Gateway API `/internal/v1`, public API `/api/v1` with OpenAPI,
job spec `kumoren.dev/job/v1` and the skill package format
([04-planes-and-contracts.md](../spec/04-planes-and-contracts.md#410-versioning-and-compatibility)).
The open question is how source code, ownership of data and releases line up with those
boundaries, without adding mandatory services or forks.

## Decision

1. **Six repositories**, split along existing contracts
   ([18-repositories.md](../spec/18-repositories.md#183-recommended-split)):
   - `kumoren` holds the docs, ADRs, the Helm chart, the Compose bundle, preflight/postflight
     packaging and `compatibility.yaml`;
   - `kumoren-hub` holds the Gleam/OTP hub, all three Wisp/Mist APIs and SSE, SQL migrations,
     the thin Elixir bridge to Ecto SQL/Postgrex and Oban OSS,
     the executors and the registry;
   - `kumoren-ui` holds the Vue/Nuxt/Pinia SPA;
   - `kumoren-runtime` holds Kumoren Engine in Gleam/OTP and the `agent` and `terminal` images,
     pinned by release, without an upstream agent dependency;
   - `kumoren-mcp` holds agentgateway configuration and policies, conformance tests and the Gleam policy proxy
     and isolated LiteLLM transport build. It does not hold third-party MCP servers;
   - `kumoren-skills` holds the skill CLI (lint, pack, sign, publish), non-executable skill data packages and the
     eval harness.
2. **Skills Hub is a repository of tools, not a service.** The registry, assignment, labels,
   signatures and eval records stay in the hub's PostgreSQL, per
   [ADR-0016](0016-registry-in-hub-postgres.md).
3. **Data ownership.** Only `kumoren-hub` writes platform and Oban schemas and owns snapshot and bundle
   manifests. Only the hub talks to S3. The engine sends snapshots to the hub and receives
   signed filtered restore views, never original archives or S3 credentials. Gateways keep no
   database: LiteLLM runs without its own database, and spend is settled into the hub. The UI keeps
   only non-sensitive preferences in the browser.
   Only the Gleam policy proxy can call hub usage APIs. Race two replicas for the last
   allowance and kill the winner after dispatch: preserve the §10 hold and reject overspend.
4. **Contracts have one source.** Schemas and the OpenAPI document live in
   `kumoren-hub/contracts/` and are published as a versioned, digested archive. Consumers pin the
   archive and generate code from it. The UI client is generated with openapi-typescript. Every hub
   merge request runs an oasdiff breaking-change gate.
5. **N/N−1.** Hub at distribution release R serves runtime, gateways, UI and skill CLI of R and
   R−1. Consumers use R features only when the hub advertises them in `features`. Removal takes two
   releases. A new major path needs an ADR. Upgrade order is hub, then gateways, then UI, then
   runtime. Rollback goes in reverse.
6. **Release train.** Components tag semver releases independently and sign them with cosign. The
   distribution `kumoren` releases every four weeks as `1.N.0`, with patch releases between trains.
   Each distribution release pins one version of each component in `compatibility.yaml`, together
   with the accepted protocol versions and a binding `rollback_to`.
7. **UI serving.** The SPA is served same-origin, as required by ADR-0036. The hub image does not
   embed the UI build. The chart copies the bundle from the pinned `kumoren-ui` image through an
   init container, and the hub serves it. A separate static container is optional, so no mandatory
   service is added.
8. **Licences.** All repositories are Apache-2.0 with DCO and a CI licence allow-list. Nuxt UI Pro,
   Oban Pro and LiteLLM `enterprise/` must not be used.

## Rejected alternatives

- **Single monorepo, as in Grafana.** This is reasonable when one team ships one version. It does
  not remove the skew between a woken runtime and a newer hub, so the matrix and the N/N−1 tests
  are needed anyway. It also mixes four toolchains in one CI and forces operators and skill authors
  to work in the application repository. It is kept as the fallback if the merge-back signals of
  [18.11](../spec/18-repositories.md#1811-when-the-split-is-wrong) persist.
- **Separate Skills Hub service with its own database.** This adds a mandatory service, reverses
  ADR-0016 and ADR-0004, and splits bundle resolution, access checks, audit and backup across two
  stores. A cross-service call would also enter `turns:next`.
- **One repository per MCP server, or every MCP server we use in `kumoren-mcp`.** Third-party
  servers are registered by reference. Vendoring them makes us their maintainer, which amounts to
  a fork.
- **Executors as separate repositories.** They share the job/checkpoint transaction with the hub
  ([ADR-0027](0027-job-checkpoint-join-one-database.md)), so no contract exists to split on.
- **Keeping a second UI next to the SPA.** Two implementations would duplicate testing and
  risk different approval semantics ([ADR-0036](0036-web-ui-vue-nuxt-pinia.md)).
- **Embedding the UI build in the hub image.** This couples hub and UI releases, so neither can
  roll back alone.
- **Lockstep versions, where all repositories share one version number.** This forces empty releases
  and hides which component changed. The distribution version already gives operators one number.

## Consequences

- Six CI configurations, a contracts archive, a matrix file and a nightly cross-repository "train
  candidate" job in `kumoren`. This is a setup cost paid once.
- The public API must cover every screen. A screen that needs a private endpoint is a defect in the
  API. Company automation gets the same API as the UI.
- Require the full §18.8.3 compatibility proof, including snapshot readers and writers,
  before permitting reverse rollout. Otherwise set `rollback_to: none` and follow §13.4.2.
- Rendering checks belong to the UI. The UI slice (diff view, 500 rows,
  5,000 log lines, token stream, reconnect without re-sending an approval) becomes Playwright
  acceptance in `kumoren-ui`. The hub measures OIDC, pod watch, SSE throughput, recovery and memory.
- The owner creates the repositories. Until then, this ADR and chapter 18 only define them.

## Verification

- Only `kumoren-hub` contains database migrations. A CI search in the other repositories finds none.
- An OpenAPI change that removes a field fails `kumoren-hub` CI through oasdiff.
- Regenerating the UI client from the pinned OpenAPI gives no diff.
- The nightly job installs the distribution with runtime R−1 and gateways R−1 against hub R and
  passes the end-to-end acceptance of chapter 16.
- A rollback drill of UI, runtime, gateway and hub within `rollback_to` loses no approval and leaves
  every running turn finished or paused at a checkpoint.
- The chart renders no Skills Hub deployment, and with defaults it renders no separate UI deployment.
- Lockfiles contain no Nuxt UI Pro, Oban Pro or LiteLLM `enterprise/` code, no embedded third-party agent,
  and no agentgateway or LiteLLM fork.
