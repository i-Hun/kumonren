# References

What we learn from other projects. No code is copied unless this page says so. Checked on 22 December 2026.

| Project | Licence | We take | We do differently |
|---|---|---|---|
| [JupyterHub](https://github.com/jupyterhub/jupyterhub) | BSD-3-Clause | One hub, a replaceable spawner for Kubernetes and Docker, a disk per user, stopping idle servers | The Docker socket belongs to a separate launcher, not to the hub |
| [FreeHand](https://github.com/microsoft/FreeHand) | MIT | One short loop, a short prompt, the model edits its own context | A sandbox and approvals, which FreeHand does not have; the full history stays in the hub |
| [Hermes Agent](https://github.com/NousResearch/hermes-agent) | MIT | Board columns, links, claims with a timeout, reasons for a block; quarantine and check of a skill before installation | PostgreSQL instead of SQLite; one private board per agent |
| [Nacos](https://nacos.io/en/) | Apache-2.0 | One registry model for skills, MCP servers, prompts and agents: versions that never change, labels that move, one draft and one version in review at a time, an invisible record looks absent | A module of the hub in PostgreSQL ([ADR-0016](adr/0016-registry-in-hub-postgres.md)); we do not run a Nacos server |
| [Multica](https://github.com/multica-ai/multica) | Apache-2.0 with extra conditions | Assigning tasks to people and agents, runs, human review | Ideas only: the licence limits hosting and embedding |
| [Orca](https://github.com/stablyai/orca) | MIT | A lead agent that splits work between workers in separate workspaces | A worker's rights are not wider than those of the person who asked |

## Components we plan to run

| Component | For | Note |
|---|---|---|
| PostgreSQL | All state | Used now |
| [agentgateway](https://github.com/agentgateway/agentgateway) | MCP traffic | Check mTLS to the policy server; the examples use plain h2c |
| [Hindsight](https://github.com/vectorize-io/hindsight) | Memory | Tenant checks are Python extensions, so a small Python plugin outside this code base is needed |
| Mattermost | Chat | The company's own server |

## Libraries

Versions are in `manifest.toml` of each package. Any maintained Hex package may be added; the pull request says why.

- `pog`: PostgreSQL client. The last release is from July 2025.
- `squirrel`: generates typed functions from `.sql` files. Used only during development.
- `wisp` and `mist`: HTTP.

## Rejected

- **LiteLLM.** It was compromised twice in 2026, and with routing and fallback switched off it only forwards requests. See [ADR-0042](adr/0042-no-litellm.md), still a proposal.
- **Oban and Ecto.** Mature, but they bring a second language. See [ADR-0040](adr/0040-one-repository-gleam-only.md).

The reasons for older choices are in the [decisions](adr/README.md).
