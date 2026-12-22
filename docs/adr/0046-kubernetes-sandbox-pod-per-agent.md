# ADR-0046: On Kubernetes the launcher creates one pod per agent itself

Status: accepted for now by the owner, 22 December 2026. OpenShell stays on Docker ([ADR-0045](0045-openshell-sandbox.md)) and remains an option here. Where claims are limited, this changes the disk of [ADR-0041](0041-launcher-and-volumes.md).

## Context
The first installation is a shared cluster where we own one namespace and add no CRD, no ClusterRole and no gVisor. Its nodes run a kernel older than Linux 6.2, and the quota of the namespace leaves no free volume claim.

## Decision
- The `kubernetes` driver of the launcher creates, reads and deletes pods of its own namespace.
- One pod per agent: approved image and labels, fixed limits, non-root, no capabilities, seccomp `RuntimeDefault`, no service account token, no Secret, `enableServiceLinks: false`. A NetworkPolicy gives it no traffic. Policies add up, so the installer checks that no other one selects the pod.
- A command goes through `pods/exec` to `run-command.sh`, the script of the Docker sandbox.
- `/sandbox` is a claim per agent. Where claims are limited, it is a directory of the agent on a claim the installation already has. Stop deletes the pod and keeps the files; remove also deletes them, on a shared claim through a last pod of that shape.
- In a shared namespace a ValidatingAdmissionPolicy and its binding limit the launcher. It creates and deletes only its own claims and pods of that shape, without other volumes, directories or host network, and reaches only their names with exec, attach and port-forward. RBAC cannot do this. Both objects are cluster-scoped, so the cluster owner applies them once, with the Role where installers may not create roles. If the owner refuses, the variant needs a namespace of its own.

## What each variant needs from the cluster
OpenShell links are 0.1.11, [our pin](../../deploy/compose/compose.yaml).

| Need | OpenShell driver | Pod per agent |
|---|---|---|
| CRD and controller | [Agent Sandbox, installed beforehand][crd]; the chart [fails without it][preflight] | none |
| ClusterRole | [yes][clusterrole]: TokenReview, nodes, namespaces, RuntimeClasses, PriorityClasses; [TokenReview admits every sandbox][tokenreview] | none |
| Other cluster-scoped objects | those of the CRD and the ClusterRole | in a shared namespace, an admission policy and its binding |
| Rights in the namespace | [Sandbox objects, pods, services, Secrets, NetworkPolicies][role] | pods: get, list, watch, create, delete; `pods/exec`: get, create; claims: the same as pods, if one per agent |
| Node kernel | [Landlock ABI 3, Linux 6.2+][kernel]; [the sandbox refuses to start below][abi] | nothing special |
| NetworkPolicy | [enforced for ingress and egress][cni] | enforced for ingress and egress |
| Kubernetes version | [1.33 tested, older untested][matrix] | 1.30+ for admission policies |
| Pods and disk per agent | by default [a workload pod and a supervisor pod][twopods], [a claim of 2 GiB][claim] | one pod; a claim or a subPath |

[crd]: https://github.com/ai-openshell/openshell/blob/v0.1.11/deploy/helm/openshell/README.md?plain=1#L153
[preflight]: https://github.com/ai-openshell/openshell/blob/v0.1.11/deploy/helm/openshell/templates/agent-sandbox-preflight.yaml#L9
[clusterrole]: https://github.com/ai-openshell/openshell/blob/v0.1.11/deploy/helm/openshell/templates/clusterrole.yaml#L21-L66
[tokenreview]: https://github.com/ai-openshell/openshell/blob/v0.1.11/crates/openshell-driver-kubernetes/src/driver.rs#L1334-L1345
[role]: https://github.com/ai-openshell/openshell/blob/v0.1.11/deploy/helm/openshell/templates/role.yaml
[kernel]: https://github.com/ai-openshell/openshell/blob/v0.1.11/docs/about/support-matrix.mdx?plain=1#L182
[abi]: https://github.com/ai-openshell/openshell/blob/v0.1.11/crates/openshell-sandbox/src/sandbox/linux/landlock.rs#L76-L86
[cni]: https://github.com/ai-openshell/openshell/blob/v0.1.11/deploy/helm/openshell/README.md?plain=1#L147
[matrix]: https://github.com/ai-openshell/openshell/blob/v0.1.11/docs/about/support-matrix.mdx?plain=1#L144
[twopods]: https://github.com/ai-openshell/openshell/blob/v0.1.11/crates/openshell-driver-kubernetes/README.md?plain=1#L68-L82
[claim]: https://github.com/ai-openshell/openshell/blob/v0.1.11/crates/openshell-driver-kubernetes/src/config.rs#L75

Tried on kind 1.32.1: a policy on `pods/exec` admits sandbox names and refuses others. The shape rule is unwritten.

## Alternatives
- **OpenShell driver.** Network rules per host and keys added outside the sandbox, but it needs an administrator and newer nodes. Our sandbox has no network and models and tools go through agentgateway ([ADR-0042](0042-models-through-agentgateway-and-litellm.md)), so neither gain is used now.
- **Docker only.** No sandbox there.
- **A command server instead of exec.** Creating pods is still needed, and a server is added.

## Price
- Estimated three slices: driver with a kind test, chart, installation manifests.
- Capacity: the first installation allows 20 pods for all its services, so few sandboxes run at once. A larger quota needs the cluster owner.
- On a shared claim an agent can fill the disk of its neighbours, and a ReadWriteOnce disk keeps every sandbox on its node.
- `get` and `list` on pods show the launcher every pod specification of the namespace. Others who may create or exec pods there can read the files of agents.
- Without the policy the launcher can read any Secret of the namespace through a new pod and run commands in any pod.
- Isolation is a container on a shared kernel: no Landlock, no network rules per host, no keys put in from outside.
- Both drivers pass one test set.

## When to decide again
The cluster allows the CRD and ClusterRole on Linux 6.2, or a sandbox needs network.
