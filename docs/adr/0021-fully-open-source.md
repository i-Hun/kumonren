# ADR-0021: Fully open source: no enterprise edition, no vendor dependencies

Status: proposed (20 December 2026). Supersedes [ADR-0012](0012-license-open-core.md).

## Context
The project owner set the rule for the whole design: Kumoren is fully open
source; any company installs and runs it itself, without us. The test for every
component: can an outside company install and run it itself, for free, without
the vendor and without us? The references show the opposite pattern: groups,
IdP sync, SCIM and audit are paid in Coder; SCIM, audit and group sync are paid
in GitLab; the permission UI is paid around Backstage.

## Decision
- Everything in the repository is **Apache-2.0**, contributions under DCO.
  There is no enterprise edition and no licence key. Features earlier marked
  "EE" (SCIM, Cedar policies, token exchange, hash-chained audit and SIEM
  export, per-user envelope encryption, chargeback, database per team, the
  `slurm` executor, air-gap tooling) are in the open roadmap.
- **No mandatory closed or cloud service.** Every dependency has a
  self-hosted default and is replaceable: any OIDC provider, any S3-compatible
  store, PostgreSQL, any OpenAI-compatible model endpoint, local embedding
  models for memory. No SaaS embeddings, no vendor IdP, no managed database
  required.
- **Licences of bundled components** must allow redistribution in an
  open-source product: Apache-2.0, MIT, BSD, MPL, PostgreSQL. Not bundled:
  BSL, SSPL, ELv2, "Apache plus conditions" (Multica, Dify), fair-code (n8n).
  AGPL components are not bundled either; a customer may run them next to
  Kumoren (for example MinIO, Plane). The bundled S3 server for pilots is
  SeaweedFS (Apache-2.0).
- **No telemetry to anyone by default.** Components that have phone-home
  switches get them pinned off in the chart (LiteLLM telemetry groups empty;
  verify silence for Hindsight and Kumoren Engine). Update checks and self-updates are off.
- **One-command install** (`helm upgrade --install` with preflight as a
  pre-install hook, or `docker compose up`), documented upgrades, migrations as a separate step (sections 4, 12).
- Optional integrations with closed systems (a SaaS model provider, a cloud
  IdP) are connections explicitly configured by the customer, never defaults.

## Rejected
- Open core (ADR-0012): contradicts the owner's rule and repeats the "SSO tax"
  pattern of the references.
- AGPL core: blocked by legal departments of on-prem customers and would
  constrain companies that extend Kumoren internally.

## Consequences
- No licence revenue from features. Sustainability is out of scope of the
  architecture.
- Every component choice in the spec carries a licence column, and the chart
  CI fails on a shipped dependency (§16.5.2) whose licence is not on the allow-list.
