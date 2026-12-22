# ADR-0046: On Kubernetes the launcher creates one pod per agent itself

Status: proposed. It is the Kubernetes decision that [ADR-0045](0045-openshell-sandbox.md) left to the owner; Docker stays on OpenShell. If accepted, it changes the disk of [ADR-0041](0041-launcher-and-volumes.md) where one claim per agent is not allowed.

## Context
The first installation is a shared cluster. We own one namespace and add no CRD, no ClusterRole and no gVisor. Its nodes run a kernel older than Linux 6.2, and the quota of the namespace leaves no free volume claim.

## Decision
- The `kubernetes` driver of the launcher creates, reads and deletes pods of its own namespace. OpenShell is not installed there.
- One pod per agent: approved image, fixed limits, non-root, no capabilities, seccomp `RuntimeDefault`, no service account token, no Secret. A NetworkPolicy denies it all traffic in and out.
- A command goes through `pods/exec` to `run-command.sh`, the script the Docker sandbox already uses.
- `/sandbox` is a claim per agent, or, where claims are limited, a `subPath` of one shared claim. Stop deletes the pod and keeps the files; remove also deletes them.
- In a shared namespace a ValidatingAdmissionPolicy limits the launcher: it creates and deletes only sandbox pods of the fixed shape, and exec, attach and port-forward reach only their names. RBAC cannot select pods by name prefix or label. The policy is a cluster-scoped object, neither a CRD nor a ClusterRole, and whoever owns the cluster has to apply it. Where installers may not create roles, the owner applies the Role too.

## What each variant needs from the cluster
OpenShell links are version 0.1.11, the one [we pin](../../deploy/compose/compose.yaml).

| Need | OpenShell driver | Pod per agent |
|---|---|---|
| CRD and controller | [Agent Sandbox, installed beforehand][crd]; the chart [fails without it][preflight] | none |
| ClusterRole | [yes][clusterrole]: TokenReview, nodes, namespaces, RuntimeClasses, PriorityClasses; [TokenReview admits every sandbox][tokenreview] | none |
| Rights in the namespace | [Sandbox objects, pods, services, Secrets, NetworkPolicies][role] | pods: get, list, watch, create, delete; `pods/exec`: get, create |
| Node kernel | [Landlock ABI 3, Linux 6.2+][kernel]; [the sandbox refuses to start below][abi] | nothing special |
| NetworkPolicy | [enforced for ingress and egress][cni] | enforced for ingress and egress |
| Kubernetes version | [1.33 tested, older untested][matrix] | 1.30+ for admission policies |
| Pods and disk per agent | by default [a workload pod and a supervisor pod][twopods], [a claim of 2 GiB][claim] | one pod; a claim or a subPath |

[crd]: https://github.com/ai-openshell/openshell/blob/v0.1.11/deploy/helm/openshell/README.md?plain=1#L153
[preflight]: https://github.com/ai-openshell/openshell/blob/v0.1.11/deploy/helm/openshell/templates/agent-sandbox-preflight.yaml#L9
[clusterrole]: https://github.com/ai-openshell/openshell/blob/v0.1.11/deploy/helm/openshell/templates/clusterrole.yaml#L20-L50
[tokenreview]: https://github.com/ai-openshell/openshell/blob/v0.1.11/crates/openshell-driver-kubernetes/src/driver.rs#L1334-L1345
[role]: https://github.com/ai-openshell/openshell/blob/v0.1.11/deploy/helm/openshell/templates/role.yaml
[kernel]: https://github.com/ai-openshell/openshell/blob/v0.1.11/docs/about/support-matrix.mdx?plain=1#L182
[abi]: https://github.com/ai-openshell/openshell/blob/v0.1.11/crates/openshell-sandbox/src/sandbox/linux/landlock.rs#L76-L86
[cni]: https://github.com/ai-openshell/openshell/blob/v0.1.11/deploy/helm/openshell/README.md?plain=1#L147
[matrix]: https://github.com/ai-openshell/openshell/blob/v0.1.11/docs/about/support-matrix.mdx?plain=1#L144
[twopods]: https://github.com/ai-openshell/openshell/blob/v0.1.11/crates/openshell-driver-kubernetes/README.md?plain=1#L68-L82
[claim]: https://github.com/ai-openshell/openshell/blob/v0.1.11/crates/openshell-driver-kubernetes/src/config.rs#L75

The pod variant needs only core Kubernetes: [RBAC](https://kubernetes.io/docs/reference/access-authn-authz/rbac/), [NetworkPolicy](https://kubernetes.io/docs/concepts/services-networking/network-policies/) and [ValidatingAdmissionPolicy](https://kubernetes.io/docs/reference/access-authn-authz/validating-admission-policy/). On Kubernetes 1.32.1 in kind, a policy on `CONNECT` of `pods/exec` let the launcher account into a pod with the sandbox name prefix and refused its neighbour.

## Alternatives
- **OpenShell driver.** One set of rules on Docker and Kubernetes, per host, method and path, and keys added outside the sandbox. It needs a cluster administrator for the CRD and the ClusterRole (the chart can be split so that they apply only those), and newer nodes. Today our sandbox has no network at all, and models and tools go through agentgateway ([ADR-0042](0042-models-through-agentgateway-and-litellm.md)), so neither gain is used.
- **Wait, keep Docker only.** No code, but no sandbox on the first installation.
- **A command server inside the sandbox instead of exec.** No `pods/exec` right, but a server of our own, its authentication and a heavier image. Take it if the cluster owner refuses exec.

## Price
- Work, an estimate: three slices — the driver with a test on kind; the chart with Role, NetworkPolicy and policy; the manifests of the installation.
- We guard what OpenShell would guard: the pod shape, the network ban and the admission policy. Without the policy the right to create pods lets the launcher read any Secret of its namespace.
- Without that one-time step of the cluster owner the variant is safe only in a namespace of its own.
- Sandboxes count against the pod, CPU and memory quotas of the namespace.
- Isolation is a container on a shared kernel. There is no Landlock layer, no network rules per host and no keys put in from outside. A sandbox that needs network is a new decision.
- With one shared claim an agent can fill the disk of all, and on a ReadWriteOnce disk every sandbox runs on one node.
- Two drivers behave differently, so both pass the same tests.

## When to decide again
The cluster allows the CRD and the ClusterRole and its nodes run Linux 6.2 or newer, or a sandbox needs network rules per host.
