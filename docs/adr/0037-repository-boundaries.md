# ADR-0037: Repository boundaries, N/N−1 contracts and a release train

Status: accepted (20 December 2026). Post-probe amendment to `5d6d9df`.

## Context
Sleeping pods and stepwise upgrades force version skew; repositories follow existing contracts.

## Decision
- Six repositories ([chapter 18](../spec/18-repositories.md)); Skills Hub is tooling.
- Only `kumoren-hub` writes platform schemas and talks to S3.
- Contracts live in `kumoren-hub/contracts/`.
- Hub R serves consumers of R and R−1.
- `kumoren` releases every four weeks with `compatibility.yaml`.
- Apache-2.0 with DCO; no Nuxt UI Pro, Oban Pro or LiteLLM `enterprise/`.

## Consequences
- Reverse rollout needs the §18.8.3 proof.
