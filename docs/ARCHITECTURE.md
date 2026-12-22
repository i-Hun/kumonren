# Architecture

Parts marked *planned* do not exist yet. The [roadmap](ROADMAP.md) says when they come.

```
 Web, Mattermost
       |
 +-----v----------------------------+
 | Hub                              |        PostgreSQL
 | sessions, rights, budget, audit  | <----> all state
 | boards, Skill Hub, MCP Hub       |
 +--+------------+------------+-----+
    |            |            |
    | start      | turn       | models, tools
    v            v            v
 Launcher      Engine       Gateway ---> providers, MCP servers
 Kubernetes    agent loop
 or Docker       |
    |            v
    +-------> Sandbox: bash, /sandbox
```

## Parts

- **Hub.** The only writer to PostgreSQL. It decides what is allowed and records what happened. One copy runs; a standby comes later.
- **Engine**. Runs the agent loop and keeps nothing important. A claim has a time limit; when it expires another engine takes the turn over. It continues from the records of the hub: a model answer is saved there and a repeated model step returns it without calling the provider again, tool reads repeat safely, and the charge is recorded once. It has no database access.
- **Sandbox**. A container where the model runs commands. It has no keys and no network. On Docker [OpenShell](adr/0045-openshell-sandbox.md) runs it, on Kubernetes it is [a pod of its own](adr/0046-kubernetes-sandbox-pod-per-agent.md).
- **Launcher**. A small service: start, stop, remove, status, and one command. Only it talks to OpenShell, which owns the Docker socket, or creates pods in Kubernetes, and it starts only the approved image.
- **Gateway** (*planned*). agentgateway is the single exit for models and MCP: it checks the hub token, limits and logs every call. Behind it LiteLLM holds provider keys. Money stays in the hub, which reserves before the call ([ADR-0042](adr/0042-models-through-agentgateway-and-litellm.md)).

**Stop.** A person may stop a turn at any moment before it ends. The hub stores the wish, and from then on the turn can get no answer. The engine learns of it at its next request or renewal, which comes within five seconds, interrupts its model call or tool and confirms. Without an engine the hub ends the turn at once; when the engine is silent, it does so after the claim expires. A model request that was already sent is paid at its true price. To interrupt a command, the engine will stop the sandbox, which keeps its files (*planned*: the engine runs no commands yet).

## Trust borders

| From | To | Rule |
|---|---|---|
| Person | Hub | Signed in; every request is checked again on the server |
| Engine | Hub | A short-lived token for one turn; the hub checks each action |
| Model | Tools | A proposal, never a permission |
| Sandbox | Anything | Nothing by default |
| Tool result, page, file | Model | Data that may be hostile; it can never widen rights |

Personal fields are removed where data enters the model request, not in the answer. Once a provider has the data, a check of the answer protects nothing.

## Agent loop (planned)

The loop is a port of the oh-my-pi turn loop ([ADR-0014](adr/0014-kumoren-engine.md#loop-amended-2026-12-22)): one short prompt, few tools, the model manages its own context.

1. The hub accepts a message and opens a turn with a budget.
2. The engine sends the context to the model through the gateway.
3. The model answers or proposes a tool call.
4. A command goes to the sandbox, and so do the [base tools](adr/0014-kumoren-engine.md#base-tools-amended-2026-12-22) for files. Any other call goes to the hub, which allows it, refuses it or asks a person.
5. The result returns to the context. The full result stays in the hub.
6. The loop ends with an answer, Stop, an empty budget or a wait for a person.

**Context.** The hub keeps the full history, which never changes. The model edits a working copy: it may drop, shorten or summarise. Losing the working copy loses no evidence.

**Two profiles.** FreeHand reports that weak models do better with a guided harness. So there is a free profile for strong models and a guided profile, with more tools and automatic summaries, for weaker or local ones.

**Waiting.** A turn that waits for a person is saved and its process ends. A new process continues it after checking rights and budget again.

## Money

1. Reserve the maximum price before the request.
2. Mark the reservation as sent.
3. Record the real price after the answer.

A sent reservation is never released automatically. If the outcome is unknown, the maximum stays counted until someone reconciles it.

## Running on Kubernetes and Docker

The model is [JupyterHub](REFERENCES.md): one hub and a replaceable spawner.

| | Kubernetes | One computer |
|---|---|---|
| Hub, engine, gateway | Deployments | Compose services |
| Sandbox | Pod | Container |
| `/sandbox` of a personal agent | PersistentVolumeClaim | Docker volume |
| Sign-in | Company OIDC | One local user |

Idle sandboxes stop; the disk stays. Team agents get a one-time sandbox without shared files or secrets. The decision and its price are in [ADR-0041](adr/0041-launcher-and-volumes.md).

## Data

Each module owns one PostgreSQL schema with the same name, for example `sessions`. Other modules never read its tables. Migrations live in `migrations/` and are never edited after they are applied.
