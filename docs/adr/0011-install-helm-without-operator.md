# ADR-0011: Install: Helm chart and in-hub reconcile, no CRD operator

Status: proposed (December 2026)

## Decision
Umbrella Helm chart driven by a `kumoren install` CLI (Go) with preflight. The
hub reconciles the few Kubernetes objects it manages (sandbox pods, jobs) and
scales the worker Deployment by pending turns through a namespace-scoped Role
(`deployments/scale`); KEDA is optional, not required. No CRDs and no ClusterRole in the core. Cluster
admin is involved once (namespace, service account, Role, quota).

## Rejected
- CRD operator in v1: CRD and cluster-wide RBAC approvals take weeks at
  enterprise customers; a second binary to maintain.
- Commercial installer frameworks as the only path: lock-in; may be added for
  specific deals.
