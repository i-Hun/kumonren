# ADR-0050: Sandboxes reach the hosts of an operator through a proxy

Status: accepted 2026-12-23. Changes [ADR-0045](0045-openshell-sandbox.md) and [ADR-0046](0046-kubernetes-sandbox-pod-per-agent.md), where a sandbox had no network at all, and settles the proxy of [ADR-0008](0008-code-sandbox.md). Changed by [ADR-0066](0066-sandbox-hosts-per-team.md): lists per team and agent.

## Context
Agents need packages and documentation, but not the whole network. OpenShell has network rules of its own. On Kubernetes there is no OpenShell, and a NetworkPolicy knows addresses, not names of hosts.

## Decision
- **One ceiling, set by the operator, empty at first.** `SANDBOX_HOSTS` in Compose, `launcher.hosts` in the chart. No sandbox gets a host outside it. Administrators and agents only narrow it ([ADR-0066](0066-sandbox-hosts-per-team.md)), and nobody is asked at the moment of a request.
- **Exact names, HTTPS on port 443.** No wildcards: the two proxies read them differently.
- **Private addresses stay closed**, even if a name on the list leads to one. The proxy resolves the name, checks the address and connects to the address it checked.
- **Docker: the proxy is OpenShell.** The launcher sends the list as the policy of a sandbox, at its creation and at every start, and a start ends only when the sandbox has loaded it.
- **Kubernetes: the proxy is [Smokescreen](https://github.com/stripe/smokescreen)**, one pod for all sandboxes, unchanged, pinned by digest, behind the proxy of the launcher. The NetworkPolicy of the sandboxes opens the launcher and nothing else, not even name lookups. A second policy limits the proxy to name lookups and HTTPS to public addresses. It runs with an empty list too, so a refusal is an answer and a line in the log, not a timeout.
- **Refusals are in a log.** Smokescreen writes each one. OpenShell keeps them in memory only, so the launcher copies them into its own log every five seconds.

## Alternatives
- **Smokescreen on Docker too.** One proxy, but OpenShell lets nothing out past its own, so there would be two in a row and two lists.
- **OpenShell on Kubernetes.** Needs rights that the first installation does not give ([ADR-0046](0046-kubernetes-sandbox-pod-per-agent.md)).
- **Network policies with names** of Cilium or Calico. They depend on the network plugin of a cluster that is not ours.
- **A proxy of our own.** Little code, but a guard that nobody else tests.
- **A person allows each host.** Packages come from a few known hosts, so questions would only teach people to say yes. [Approvals](0034-approval-card-and-scopes.md) stay for actions.

## Consequences
- A host on the list can receive what the agent knows. The list is a decision about data, not only about packages.
- Whoever shares a server with an allowed host may be reachable through it. OpenShell opens the TLS connection and compares the names. Smokescreen does not.
- A mirror of packages inside the company has a private address, so it stays closed. It needs a decision of its own.
- If the proxy is down, commands run and their requests fail.
- OpenShell lets a host that is named exactly lead to a private address. We mark every host as proposed by its advisor, which takes this right away. The mark is meant for OpenShell itself, so `deploy/compose/sandbox-smoke.sh` proves it before every change of version.
- A connection that does not go to the proxy is dropped by the NetworkPolicy, and only some network plugins write that down.
- The log of Smokescreen has the address of the launcher, not the name of the agent. The launcher logs what its own list refuses, with the name.
- The launcher may miss refusals of the last seconds before a sandbox is removed or OpenShell restarts, and OpenShell drops some when a sandbox makes thousands a second. After its own restart the launcher repeats what OpenShell still knows.
- On Kubernetes the proxy takes one more pod of the quota and needs a direct way to the internet.
