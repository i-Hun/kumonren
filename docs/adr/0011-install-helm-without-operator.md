# ADR-0011: Install: Helm chart and in-hub reconcile, no CRD operator

Status: proposed (December 2026); amended 20 December 2026.

## Context
Enterprise clusters approve CRDs and cluster-wide RBAC slowly.

## Decision
- Umbrella Helm chart plus preflight. `kumoren install` is a mode of the hub image (`kumoren preflight|install` or a Helm pre-install hook); no Go installer.
- The hub reconciles its objects (agent pods, compute jobs) through a namespace-scoped Role (verbs in [§11](../spec/11-company-infrastructure.md)); compute may use a second namespace with its own Role.
- No CRDs, no ClusterRole in the core. Cluster admin acts once (namespace, service account, Role, quota).

## Consequences
- No operator binary to maintain; commercial installers may be added per deal, never as the only path.
