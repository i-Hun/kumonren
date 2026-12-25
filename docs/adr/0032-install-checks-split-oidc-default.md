# ADR-0032: Install checks split, OIDC default

Status: accepted 2026-12-20. Closes review B12. Amends [ADR-0011](0011-install-helm-without-operator.md). [ADR-0052](0052-no-object-storage-yet.md) dropped the check of object storage; the hub now makes it at its start ([ADR-0071](0071-large-bytes-in-s3.md)).

## Context
Pre-install checks assumed objects not yet installed; CLI and Helm paths could drift.

## Decision
- Preflight `PF-*` checks external dependencies; postflight `PO-*` checks release objects; both repeat on upgrade.
- Company OIDC is the default; bundled Keycloak optional.
- Class names proven by probes; CloudNativePG is a cluster-admin prerequisite.
- CLI and Helm run the same Jobs; users admitted only after postflight passes.
- Rules: [§12](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/12-installation.md).

## Consequences
- Misconfigured classes fail at install.
