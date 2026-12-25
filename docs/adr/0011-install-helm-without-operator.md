# ADR-0011: Install: Helm chart and in-hub reconcile, no CRD operator

Status: accepted 2026-12-23, proposed 2026-12; amended 2026-12-20. Sandboxes are started by the launcher, not the hub ([ADR-0041](0041-launcher-and-volumes.md)). Not built yet: `kumonren preflight` and `install`, compute jobs.

## Context
Enterprise clusters approve CRDs and cluster-wide RBAC slowly.

## Decision
- Umbrella Helm chart plus preflight; `kumonren install` is a hub-image mode (`kumonren preflight|install` or Helm pre-install hook); no Go installer.
- The hub reconciles agent pods and compute jobs via a namespace-scoped Role (verbs: [§11](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/11-company-infrastructure.md)); compute may use a second namespace with its own Role.
- No CRDs or ClusterRole in the core; cluster admin acts once (namespace, service account, Role, quota).

## Consequences
- No operator binary; commercial installers may be added per deal, never as the only path.
