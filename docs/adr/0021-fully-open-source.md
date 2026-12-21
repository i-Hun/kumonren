# ADR-0021: Fully open source: no enterprise edition, no vendor dependencies

Status: proposed (20 December 2026). Supersedes [ADR-0012](0012-license-open-core.md).

## Context
Any company must install and run Kumoren itself, free, without the vendor or us.

## Decision
- Everything **Apache-2.0** with DCO; no enterprise edition or licence key. SCIM, Cedar, token
  exchange, hash-chained audit/SIEM export, per-user envelope encryption, chargeback, database per
  team, `slurm` executor and air-gap tooling are on the open roadmap.
- No mandatory closed or cloud service; replaceable self-hosted defaults (any OIDC, S3, PostgreSQL,
  OpenAI-compatible endpoint, local embeddings); pilot S3 is SeaweedFS.
- Bundle only Apache-2.0, MIT, BSD, MPL, PostgreSQL licences; never BSL, SSPL, ELv2, "Apache plus
  conditions", fair-code or AGPL.
- No telemetry, phone-home or self-update by default.
- One-command install (`helm upgrade --install` or `docker compose up`); migrations separate.

## Consequences
- Chart CI fails on a shipped dependency outside the allow-list (§16.5.2).
