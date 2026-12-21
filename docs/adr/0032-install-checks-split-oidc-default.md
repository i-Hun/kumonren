# ADR-0032: Install checks split, OIDC default

Status: accepted (20 December 2026). Closes review B12. Amends
[ADR-0011](0011-install-helm-without-operator.md).

## Context
Pre-install checks assumed objects not yet installed, and CLI and Helm paths could drift.

## Decision
- Preflight `PF-*` checks external dependencies; postflight `PO-*` checks release objects; both
  repeat on upgrade.
- Company OIDC is the default; bundled Keycloak is optional.
- Class names are proven by probes; CloudNativePG is a cluster-admin prerequisite.
- CLI and Helm run the same Jobs; users are admitted only after postflight passes.
- `PF-S3-02` proves object versioning.
- Rules: [chapter 12](../spec/12-installation.md).

## Consequences
- Misconfigured classes fail at install.
