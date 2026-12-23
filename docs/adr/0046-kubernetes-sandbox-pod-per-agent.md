# ADR-0046: On Kubernetes the launcher creates one pod per agent itself

Status: accepted for now by the owner, 22 December 2026. OpenShell stays on Docker ([ADR-0045](0045-openshell-sandbox.md)) and remains an option here. The disk still follows [ADR-0041](0041-launcher-and-volumes.md).

## Context
The first installation is a shared cluster where we own one namespace and add no CRD, no ClusterRole and no gVisor. Its nodes run a kernel older than Linux 6.2, and the quota of the namespace leaves no free volume claim.

## Decision
- The `kubernetes` driver of the launcher creates, reads and deletes pods of its own namespace.
- One pod per agent: approved image and labels, fixed limits, non-root, a read-only root, no capabilities, seccomp `RuntimeDefault`, no service account token, no mounted Secret, `enableServiceLinks: false`. A NetworkPolicy gives it no traffic but to the proxy of [ADR-0050](0050-sandbox-egress.md). Policies add up, so the installer checks that no other one selects the pod.
- A command goes through `pods/exec` to `run-command.sh`, the script of the Docker sandbox.
- A command writes only to `/sandbox`, `/tmp` and shared memory. `/tmp` lives as long as the pod and counts towards its disk limit. A pod from before this rule is replaced at its next start.
- `/sandbox` is a claim per agent. Stop deletes the pod and keeps the files; remove deletes the claim. Shared disks are not implemented. The installation above needs quota first.
- A cluster administrator installs the [pod policy and binding](../../deploy/dev.example.yaml) separately. They restrict pod creation by the launcher account in one namespace, not exec, deletion or claim creation. Use a dedicated namespace and trust the launcher with all its pods and claims.

## What each variant needs from the cluster
OpenShell links are 0.1.11, [our pin](../../deploy/compose/compose.yaml).

| Need | OpenShell driver | Pod per agent |
|---|---|---|
| CRD and controller | [Agent Sandbox, installed beforehand][crd]; the chart [fails without it][preflight] | none |
| ClusterRole | [yes][clusterrole]: TokenReview, nodes, namespaces, RuntimeClasses, PriorityClasses; [TokenReview admits every sandbox][tokenreview] | none |
| Other cluster-scoped objects | those of the CRD and the ClusterRole | an admission policy and its binding |
| Rights in the namespace | [Sandbox objects, pods, services, Secrets, NetworkPolicies][role] | pods: get, list, create, delete; `pods/exec`: get, create; claims, if one per agent: get, create, delete |
| Node kernel | [Landlock ABI 3, Linux 6.2+][kernel]; [the sandbox refuses to start below][abi] | nothing special |
| NetworkPolicy | [enforced for ingress and egress][cni] | enforced for ingress and egress |
| Kubernetes version | [1.33 tested, older untested][matrix] | 1.32+ for the charts; CI runs 1.32.1 and 1.35.8 |
| Pods and disk per agent | by default [a workload pod and a supervisor pod][twopods], [a claim of 2 GiB][claim] | one pod; one claim |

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

On kind 1.32.1 and 1.35.8 the pod policy rejects a missing network label even if the request has no labels at all.

## Alternatives
- **OpenShell driver.** Network rules per host and keys added outside the sandbox, but it needs an administrator and newer nodes. Hosts go through our own proxy ([ADR-0050](0050-sandbox-egress.md)), and models and tools through agentgateway ([ADR-0042](0042-models-through-agentgateway-and-litellm.md)), so neither gain is needed now.
- **Docker only.** No sandbox there.
- **A command server instead of exec.** Creating pods is still needed, and a server is added.

## Price
- Estimated three slices: driver with a kind test, chart, installation manifests.
- Capacity: the first installation allows 20 pods for all its services, so few sandboxes run at once. A larger quota needs the cluster owner.
- On a shared claim an agent can fill the disk of its neighbours, and a ReadWriteOnce disk keeps every sandbox on its node.
- `get` and `list` on pods show the launcher every pod specification of the namespace. It lists pods to find idle ones. Others who may create or exec pods there can read the files of agents.
- Without the policy the launcher can read any Secret of the namespace through a new pod. Even with the policy it can run commands in any pod.
- Isolation is a container on a shared kernel: no Landlock, no network rules per method and path, no keys put in from outside.
- Both drivers pass one test set.

## When to decide again
The cluster allows the CRD and ClusterRole on Linux 6.2.
