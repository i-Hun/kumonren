# ADR-0037: Repository boundaries, N/N−1 contracts and a release train

Status: superseded by [ADR-0040](0040-one-repository-gleam-only.md).

## Context
Sleeping pods and stepwise upgrades force version skew; repositories follow existing contracts.

## Decision
- Six repositories ([chapter 18](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/18-repositories.md)); Skills Hub is tooling.
- Only `kumonren-hub` writes platform schemas and talks to S3.
- Contracts live in `kumonren-hub/contracts/`.
- Hub R serves consumers of R and R−1.
- `kumonren` releases every four weeks with `compatibility.yaml`.
- Apache-2.0 with DCO; no Nuxt UI Pro, Oban Pro or LiteLLM `enterprise/`.

## Consequences
- Reverse rollout needs the §18.8.3 proof.
