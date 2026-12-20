# ADR-0011: Install: Helm chart and in-hub reconcile, no CRD operator

Status: proposed (December 2026)
Amended 20 December 2026: the installer is a mode of the Gleam/OTP hub release ([ADR-0018](0018-hub-and-ui-elixir-liveview.md)).

## Decision
Umbrella Helm chart plus preflight. `kumoren install` is a mode of the hub
image (`docker run … kumoren preflight|install` or a Helm pre-install hook),
not a separate Go binary. The hub reconciles the Kubernetes objects it manages
(agent pods, compute jobs and, later, interactive sessions) through a namespace-scoped
Role (exact verbs in §11.10, including scoped `get` on `pods/log`); compute may live in a second
namespace with its own Role. No CRDs and no ClusterRole in the core. Cluster
admin is involved once (namespace, service account, Role, quota).

## Rejected
- CRD operator in v1: CRD and cluster-wide RBAC approvals take weeks at
  enterprise customers; a second binary to maintain.
- Commercial installer frameworks as the only path: lock-in; may be added for
  specific deals.
- Installer CLI in Go: a single static binary is convenient, but it is a third
  language of our own for a few hundred lines of preflight; the hub image
  already contains everything preflight needs.
