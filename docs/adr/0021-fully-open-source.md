# ADR-0021: Fully open source: no enterprise edition, no vendor dependencies

Status: accepted 2026-12-23, proposed 2026-12-20. Supersedes [ADR-0012](0012-license-open-core.md). [ADR-0052](0052-no-object-storage-yet.md) dropped the S3 store, ADR-0071 brings one back. Not built yet: the licence scan in CI.

## Context
Any company must install and run Kumoren itself, free, without the vendor or us.

## Decision
- Everything **Apache-2.0** with DCO; no enterprise edition or licence key. SCIM, Cedar, token exchange, hash-chained audit/SIEM export, per-user envelope encryption, chargeback, database per team, `slurm` executor and air-gap tooling are on the open roadmap.
- No mandatory closed or cloud service; replaceable self-hosted defaults (any OIDC, PostgreSQL, OpenAI-compatible endpoint, local embeddings).
- Bundle only Apache-2.0, MIT, BSD, MPL, PostgreSQL, ISC licences; never BSL, SSPL, ELv2, "Apache plus conditions", fair-code or AGPL. One exception of the owner, 2026-12-24: Garage in Compose ([ADR-0071](0071-large-bytes-in-s3.md)).
- No telemetry, phone-home or self-update by default.
- One-command install (`helm upgrade --install` or `docker compose up`); migrations separate.

## Consequences
- CI licence scan fails on a shipped dependency outside the licence allow-list (§3.5).
