# ADR-0083: Hosts of sandboxes per team and agent, changed without a restart

Status: proposed 2026-12-24, together with its code. Changes [ADR-0050](0050-sandbox-egress.md). Needed by [#288](https://github.com/i-Hun/kumonren/issues/288).

## Context
One list for the installation is too wide for most teams and too narrow for one. A team needs its own mirror or interface, and a change must not wait for the operator or stop what runs.

## Decision
- **The list of the operator is the ceiling.** `SANDBOX_HOSTS` and `launcher.hosts` stay, and nothing else adds to it.
- **An administrator narrows it**, for a team or for the company, through the public API; the web UI has it on the pages of teams. Whoever manages a team sees its list. A team with a list has that one, any other conversation has the list of the company, and without either the ceiling holds. The lists are in `egress.list`, stored together with their entry in the action log.
- **An agent may only narrow further**, with `hosts` in its file. A part of a split ([ADR-0080](0080-split-work-among-executors.md)) reaches no host that the agent version of its lead does not name.
- **The hub tells the launcher at every admission** of a command or a start, so a change holds for the next one. If the hub cannot read the list or the agent, nothing runs.
- **One sandbox, several operations:** it gets only what all that run allow. Conversations of one person share a sandbox.
- **Docker:** the launcher gives OpenShell a new policy and waits until the sandbox has loaded it.
- **Kubernetes:** the launcher is the proxy of the sandboxes, in front of Smokescreen. It knows the caller by the address of its pod, takes only `CONNECT host:443`, checks the list and sends Smokescreen a request of its own. Smokescreen still looks up the name and refuses private addresses. The gate relays nothing of the caller until Smokescreen agreed, and checks the list again for every piece it relays: once the host is off it, the tunnel is closed.
- **A start holds the turn of its sandbox** until the sandbox runs with its list. An operation that gets no turn in ten minutes does not run.
- **The gate is bounded.** A request has ten seconds to arrive, and one address has 64 connections at most.
- **Refusals go to the action log** with the sandbox and the host, or a short reason such as `head-timeout`. The gate tells those of its own and of Smokescreen. The launcher repeats a report until the hub takes it, and repeats of one sandbox and host within ten seconds are one.

## Alternatives
- **One Smokescreen for each list.** A change would rewrite NetworkPolicies and restart proxies, and the launcher would need the right to make both.
- **Client certificates for sandboxes**, so that one Smokescreen tells them apart. Every sandbox would hold a key, and common programs do not send a certificate to a proxy.
- **A fork of Smokescreen in Go.** A second language and a proxy of ours that follows somebody else's.
- **The hub sends changes to the launcher.** A lost message would leave a sandbox wider than the list.

## Consequences
- The launcher keeps the lists of sandboxes in memory. After its restart the proxy on Kubernetes refuses a sandbox until its next operation. On Docker OpenShell keeps the policy it had.
- A program that stays behind a command keeps the list of the last operation until the next one.
- On Kubernetes an open tunnel is checked only when the caller sends: a server that only sends keeps sending until the connection ends. On Docker this is up to OpenShell.
- Reports wait in memory, 256 at most and 32 of one sandbox. A restart of the launcher loses them, and hosts beyond these limits within ten seconds are not recorded; the log of the launcher says so.
- A caller that Kubernetes does not name is refused and only logged by the launcher.
- A call with the administrator token of the launcher, without a turn, has the whole ceiling.
- On Kubernetes all traffic of sandboxes goes through the launcher, so it stops while the launcher restarts.
