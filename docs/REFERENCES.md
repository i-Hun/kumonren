# References

What we learn from other projects. No code is copied unless this page says so. Checked on 23 December 2026.

| Project | Licence | We take | We do differently |
|---|---|---|---|
| [JupyterHub](https://github.com/jupyterhub/jupyterhub) | BSD-3-Clause | One hub, a replaceable spawner for Kubernetes and Docker, a disk per user, stopping idle servers | The Docker socket belongs to a separate launcher, not to the hub |
| [FreeHand](https://github.com/microsoft/FreeHand) | MIT | One short loop, a short prompt, the model edits its own context | A sandbox and approvals, which FreeHand does not have; the full history stays in the hub |
| [OpenClaw Enterprise](https://github.com/openclaw/openclaw-enterprise) | MIT | OpenShell as the sandbox, placeholders instead of keys, versions of an agent that never change, a check of a skill before publishing | A lost sandbox comes back by itself; approvals are checked where the action happens, so a script cannot go around them |
| [Hermes Agent](https://github.com/NousResearch/hermes-agent) | MIT | Board columns, links, claims with a timeout, reasons for a block; quarantine and check of a skill before installation | PostgreSQL instead of SQLite; one private board per agent |
| [Nacos](https://nacos.io/en/) | Apache-2.0 | One registry model for skills, MCP servers, prompts and agents: versions that never change, labels that move, one draft and one version in review at a time, an invisible record looks absent | A module of the hub in PostgreSQL ([ADR-0016](adr/0016-registry-in-hub-postgres.md)); we do not run a Nacos server |
| [Multica](https://github.com/multica-ai/multica) | Apache-2.0 with extra conditions | Assigning tasks to people and agents, runs, human review | Ideas only: the licence limits hosting and embedding |
| [Omnara](https://github.com/omnara-ai/omnara) | Apache-2.0 | Leases on a turn, a step and its event in one transaction, no blind repeat of a tool call with an unknown outcome | Money, approvals, delegated rights and restore, each with a test ([ADR-0047](adr/0047-where-we-must-be-better.md)) |
| [oh-my-pi](https://github.com/can1357/oh-my-pi) | MIT | The turn loop and the base tools, ported to Gleam ([NOTICE](../NOTICE), [ADR-0014](adr/0014-kumoren-engine.md)) | A platform for many people, not a local program: the journal is in PostgreSQL, commands run in a sandbox, a call with an unknown outcome is not run again |
| [Orca](https://github.com/stablyai/orca) | MIT | A lead agent that splits work between workers in separate workspaces | A worker's rights are not wider than those of the person who asked |

## Components we plan to run

| Component | For | Note |
|---|---|---|
| PostgreSQL | All state | Used now |
| [OpenShell](https://github.com/ai-openshell/openshell) | Sandboxes | Apache-2.0, used now, not changed by us, telemetry off ([ADR-0045](adr/0045-openshell-sandbox.md)) |
| [Smokescreen](https://github.com/stripe/smokescreen) | The way out of sandboxes on Kubernetes | MIT, used now, not changed by us, pinned by digest ([ADR-0050](adr/0050-sandbox-egress.md)) |
| [agentgateway](https://github.com/agentgateway/agentgateway) | Model and MCP traffic | Mutual TLS to the decision server works in 1.8.1; what the hub needs for it is in [ADR-0006](adr/0006-mcp-hub.md) |
| [LiteLLM](https://github.com/BerriAI/litellm) | Provider keys and formats | MIT core only; routing, retries, fallback and spend database off; pinned by digest ([ADR-0042](adr/0042-models-through-agentgateway-and-litellm.md)) |
| [Hindsight](https://github.com/vectorize-io/hindsight) | Memory | Tenant checks are Python extensions, so a small Python plugin outside this code base is needed |
| Mattermost | Chat | The company's own server |

## Libraries

Versions are in `manifest.toml` of each package. Any maintained Hex package may be added, Elixir included; the pull request says why.

- `pog`: PostgreSQL client. The last release is from July 2025.
- `squirrel`: generates typed functions from `.sql` files. Used only during development.
- `wisp` and `mist`: HTTP.
- `grpcbox`: gRPC, for OpenShell.

The reasons for older choices are in the [decisions](adr/README.md).
