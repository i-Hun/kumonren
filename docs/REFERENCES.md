# References

What we learn from other projects. No code is copied unless this page says so. Checked on 23 December 2026.

| Project | Licence | We take | We do differently |
|---|---|---|---|
| [JupyterHub](https://github.com/jupyterhub/jupyterhub) | BSD-3-Clause | One hub, a replaceable spawner for Kubernetes and Docker, a disk per user, stopping idle servers | The Docker socket belongs to a separate launcher, not to the hub |
| [FreeHand](https://github.com/microsoft/FreeHand) | MIT | One short loop, the model edits its own context; the `free` prompt is adapted from it ([NOTICE](../NOTICE)) | A sandbox and approvals, which FreeHand does not have; the full history stays in the hub |
| [OpenClaw Enterprise](https://github.com/openclaw/openclaw-enterprise) | MIT | OpenShell as the sandbox, placeholders instead of keys, versions of an agent that never change, a check of a skill before publishing | A lost sandbox comes back by itself; approvals are checked where the action happens, so a script cannot go around them |
| [Hermes Agent](https://github.com/NousResearch/hermes-agent) | MIT | Board columns, links, claims with a timeout, reasons for a block; quarantine and check of a skill before installation | PostgreSQL instead of SQLite; one private board per agent |
| [Nacos](https://nacos.io/en/) | Apache-2.0 | One registry model for skills, MCP servers, prompts and agents: versions that never change, labels that move, one draft and one version in review at a time, an invisible record looks absent | A module of the hub in PostgreSQL ([ADR-0016](adr/0016-registry-in-hub-postgres.md)); we do not run a Nacos server |
| [Multica](https://github.com/multica-ai/multica) | Apache-2.0 with extra conditions | Assigning tasks to people and agents, runs, human review | Ideas only: the licence limits hosting and embedding |
| [Omnara](https://github.com/omnara-ai/omnara) | Apache-2.0 | Leases on a turn, a step and its event in one transaction, no blind repeat of a tool call with an unknown outcome | Money, approvals, delegated rights and restore, each with a test ([ADR-0047](adr/0047-where-we-must-be-better.md)) |
| [oh-my-pi](https://github.com/can1357/oh-my-pi) | MIT | The turn loop and the base tools, ported to Gleam; the `guided` prompt is adapted from its system prompt ([NOTICE](../NOTICE), [ADR-0014](adr/0014-kumonren-engine.md)) | A platform for many people, not a local program: the journal is in PostgreSQL, commands run in a sandbox, a call with an unknown outcome is not run again |
| [Orca](https://github.com/stablyai/orca) | MIT | A lead agent that splits work between workers in separate workspaces | A worker's rights are not wider than those of the person who asked |

## Components we plan to run

| Component | For | Note |
|---|---|---|
| PostgreSQL | All state but the bytes of files | Used now |
| [Garage](https://garagehq.deuxfleurs.fr) | A stand-in for your S3 server in Compose | AGPL-3.0, an exception, not changed by us ([ADR-0071](adr/0071-large-bytes-in-s3.md)) |
| [OpenShell](https://github.com/ai-openshell/openshell) | Sandboxes | Apache-2.0, used now, not changed by us, telemetry off ([ADR-0045](adr/0045-openshell-sandbox.md)) |
| [Smokescreen](https://github.com/stripe/smokescreen) | The way out of sandboxes on Kubernetes and of web search | MIT, used now, not changed by us, pinned by digest ([ADR-0050](adr/0050-sandbox-egress.md)) |
| [mcp-searxng](https://github.com/ihor-sokoliuk/mcp-searxng), [SearXNG](https://github.com/searxng/searxng) | Web search | MIT; AGPL-3.0, a separate service. Optional, not changed by us, pinned by digest ([ADR-0061](adr/0061-web-search.md)) |
| [agentgateway](https://github.com/agentgateway/agentgateway) | Model and MCP traffic | Mutual TLS to the decision server works in 1.8.1; what the hub needs for it is in [ADR-0006](adr/0006-mcp-hub.md) |
| [LiteLLM](https://github.com/BerriAI/litellm) | Provider keys and formats | MIT core only; routing, retries, fallback and spend database off; pinned by digest ([ADR-0042](adr/0042-models-through-agentgateway-and-litellm.md)) |
| [Hindsight](https://github.com/vectorize-io/hindsight) | Memory | MIT, used now, not changed by us, pinned by digest. No plugin is needed ([ADR-0020](adr/0020-memory-layer.md)) |
| Mattermost | Chat | The company's own server |

## Libraries

Versions are in `manifest.toml` of each package. Any maintained Hex package may be added, Elixir included; the pull request says why.

- `pog`: PostgreSQL client. The last release is from July 2025.
- `squirrel`: generates typed functions from `.sql` files. Used only during development.
- `wisp` and `mist`: HTTP.
- `grpcbox`: gRPC client, for OpenShell.
- `cowboy`: gRPC server, for agentgateway ([ADR-0006](adr/0006-mcp-hub.md#what-the-gateway-needs-from-the-hub)).

## Tried and not taken

**[glinter](https://hex.pm/packages/glinter) 2.19.2**, a linter for Gleam, run on 23 December 2026 on `d620995`: 202 files of `src/`, without generated SQL.

- It gave 1,376 findings with its default rules. 1,117 ask for argument labels. Of 72 "unused" exports 47 are used by another package, because it reads one package at a time. Its three errors are the `panic` that [CODE.md](CODE.md#rules) allows, so it would stop CI.
- Three of its rules look for lost errors: 46 findings, one of them a real defect, a damaged saved answer reported as a passing failure. It does not look at `result.replace_error`, which hides an error the same way and stands in 75 lines.
- The compiler and `check_code.py` already refuse `panic`, `todo`, `let assert`, duplicate imports, unused private code and unused results. Glinter also sees a forgotten `echo`, a division by a literal zero and `let _ =` on a result. We had none of the first two, and `check_code.py` now refuses `echo` too.
- It has one author, and its last release is from July 2026. It would add ten packages.

So it is no gate in CI. Look again when it reads several packages as one project.

The reasons for older choices are in the [decisions](adr/README.md).
