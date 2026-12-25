# Comparison with Omnara and OpenClaw Enterprise

Checked on 24 December 2026 against [Omnara `8e09e96a`](https://github.com/omnara-ai/omnara/tree/8e09e96a/docs), [OpenClaw Enterprise `eef0ea3`](https://github.com/openclaw/openclaw-enterprise/tree/eef0ea3/docs) and Kumonren `main` at `90006799`. Competitor cells come from their documentation and source; nothing of theirs was run. For Kumonren `yes` means code on `main` with a test in CI; `partial` and `no` are gaps. Cards are the maintainer's work queue. Read the table again at each acceptance.

## Chat and clients

Sources: Omnara [sending-input.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/events/sending-input.mdx), [overview.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/api/overview.mdx), [overview.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/integrations/overview.mdx), [discord.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/integrations/discord.mdx), [mcp-server.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/mcp-server.mdx), [webhooks.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/events/webhooks.mdx); OCE [console.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/console.md), [channels.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/guides/integrations/channels.md), [cli.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/cli.md), [agent-http-chat.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/agent-http-chat.md), [channel drivers](https://github.com/openclaw/openclaw-enterprise/tree/eef0ea3/apps/controller/src/drivers/channel). Omnara answers in Discord server channels and threads, not in direct messages.

| Capability | Omnara | OCE | Kumonren | Issue | Card |
|---|---|---|---|---|---|
| Web chat with live replies, steps, Stop, approvals | yes | yes (runtime UI) | partial | #197 | t_8473c7c0 |
| List, rename and delete conversations | yes | yes | no | #224 | t_0d8df842 |
| Files attached and handed back | yes | yes | no | #246 | t_4e15de7a |
| Questions to the person with choices | yes | partial | no | #284 | t_7a4ca29a |
| Voice dictation | no | partial | no | #229 | t_9f88ef5d |
| Web UI on a phone | partial | no | no | #306 | t_edf8005e |
| Personal instructions | yes | yes | no | #228 | t_a22a1670 |
| Mattermost direct messages | no | no | yes | — | — |
| Slack | yes | yes | no | #298 | t_377d1cd6 |
| Microsoft Teams | no | yes | no | #299 | t_7d104cfd |
| Telegram | no | no | no | #339 | t_6aeb7422 |
| Discord | yes | no | no | #340 | t_63cbcd63 |
| WhatsApp | no | no | no | #341 | t_3e4cbb18 |
| Command-line client | yes | yes | no | #295 | t_d1a73e06 |
| HTTP API with event stream and idempotent retries | yes | partial | yes | — | — |
| Personal and service API keys, request limits | yes | yes | no | #294 | t_cb548929 |
| Kumonren offered as an MCP server | yes | no | no | #296 | t_a1ec8c17 |
| Outbound signed webhooks | yes | no | no | #297 | t_6975e72c |

## Agent loop, models, tools

Sources: Omnara [built-in.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/tools/built-in.mdx), [configuration.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/agents/configuration.mdx), [model-providers.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/organization/model-providers.mdx), [prompt_cache.go](https://github.com/omnara-ai/omnara/blob/8e09e96a/internal/model/prompt_cache.go), [mcp.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/tools/mcp.mdx); OCE [configuration.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/configuration.md), [repository-credentials.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/repository-credentials.md), [namespace-plugin-releases.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/namespace-plugin-releases.md).

| Capability | Omnara | OCE | Kumonren | Issue | Card |
|---|---|---|---|---|---|
| Durable turns: journal, recovery, Stop, steering | yes | partial | yes | — | — |
| Context compaction | yes | yes | yes | — | — |
| Provider prompt cache | yes | partial | no | #283 | t_6c5e1d93 |
| Several models, personal choice | yes | yes | no | #227 | t_5a140510 |
| Provider formats, key failover, reasoning effort | yes | partial | no | #285 | t_cf7c20a5 |
| Web search and page reading | yes | partial | no | #245 | t_e8825334 |
| Shell and files in a sandbox | yes | yes | yes | — | — |
| Background processes | yes | yes | no | #286 | t_c8a64aef |
| Tool definitions loaded on demand | yes | partial | no | #293 | t_43223d61 |
| Many tool calls from a script with one approval | partial | no | no | #316 | t_3ad30a05 |
| Remote MCP servers with access control | yes | yes | yes | — | — |
| MCP call in the person's own name | no | yes | yes | #226 | t_b92957a0 |
| Work with code in GitLab | no | no | no | #247 | t_22a05e10 |
| Work with code on GitHub | yes | yes | no | #291 | t_1a0c17e2 |

## Agents, teams, work

Sources: Omnara [overview.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/agents/overview.mdx), [multi-agent.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/agents/multi-agent.mdx), [skills.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/tools/skills.mdx); OCE [agents.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/agents.md), [agent-automations.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/agent-automations.md), [presets.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/presets.md).

| Capability | Omnara | OCE | Kumonren | Issue | Card |
|---|---|---|---|---|---|
| Agents written by teams, versioned | yes | yes | yes | — | — |
| Agents picked and edited in the web | yes | yes | no | #304 | t_ad7153c9 |
| Ready agent templates | yes | yes | no | #317 | t_27c01838 |
| Subagents and delegation | yes | yes | yes | #69 | t_c11f4d77 |
| One agent asks another | yes | yes | no | #310 | t_38aab493 |
| Team board with human acceptance | no | no | partial | #68 | t_e1be5932 |
| Goal work with an independent check | no | partial | partial | #134 | t_b2153b10 |
| Schedules, webhooks and wake-ups | yes | partial | no | #135 | t_d489326e |
| Skills with versions, review, sharing | yes | partial | yes | — | — |
| Skill and plugin package import | partial | yes | no | #292 | t_58dc5174 |
| Memory the agent reads and writes, with search | partial | partial | no | #70 | t_7b9a4cef |
| Memory screen | yes | partial | no | #305 | t_0892e939 |
| Import from another platform | partial | partial | no | #231 | t_1d58de5f |

## Sandbox, machines, keys

Sources: Omnara [overview.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/machines/overview.mdx), [pools.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/machines/pools.mdx), [secrets.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/organization/secrets.mdx), [configuration.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/self-hosting/configuration.mdx); OCE [compute-matrix.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/drivers/compute-matrix.md), [sandbox-policies.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/sandbox-policies.md), [credential-sources.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/credential-sources.md).

| Capability | Omnara | OCE | Kumonren | Issue | Card |
|---|---|---|---|---|---|
| Sandbox on Docker and Kubernetes, lasting disk | yes | yes | yes | — | — |
| Image and size per agent | yes | partial | no | #287 | t_a0843ce5 |
| Egress rules per team and agent | partial | yes | partial | #288 | t_1ffdf877 |
| Allowed API from the sandbox with an injected key | partial | yes | no | #289 | t_542f9f07 |
| A person's own machine | yes | partial | no | #290 | t_0c708840 |
| Keys encrypted at rest | yes | yes | yes | — | — |
| Rotation of the sealing secret | yes | partial | no | #309 | t_9f8aa62e |

## Company control and operation

Sources: Omnara [members.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/organization/members.mdx), [budgets.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/organization/budgets.mdx), [traces.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/events/traces.mdx), [deployment.mdx](https://github.com/omnara-ai/omnara/blob/8e09e96a/docs/self-hosting/deployment.mdx); OCE [authorization.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/authorization.md), [scim-users.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/guides/deploy/scim-users.md), [audit-log.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/guides/topics/audit-log.md), [metrics.md](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/docs/reference/metrics.md), [deployments.yaml](https://github.com/openclaw/openclaw-enterprise/blob/eef0ea3/deploy/helm/openclaw-enterprise/templates/deployments.yaml).

| Capability | Omnara | OCE | Kumonren | Issue | Card |
|---|---|---|---|---|---|
| Company sign-in (OIDC), revocation | yes | yes | yes | — | — |
| Who may enter, admin page | yes | yes | partial | #223 | t_90033a53 |
| Directory provisioning (SCIM, groups) | no | yes | no | #307 | t_9698fcd7 |
| Teams and roles | yes | yes | yes | — | — |
| Spend limits per person and team | partial | no | yes | — | — |
| Spend and limits in web and API | yes | no | partial | #300 | t_dce39c06 |
| Audit log read and export | no | yes | partial | #301 | t_bde403a2 |
| MCP servers managed in the web | yes | yes | no | #303 | t_5d4d609b |
| Metrics, readiness, alerts | yes | partial | no | #302 | t_cd90a6ac |
| Traces over OTLP | yes | yes | no | #230 | t_63321c0a |
| Deletion of data and retention | yes | partial | no | #308 | t_e8da3166 |
| Backup with a tested restore | no | no | yes | — | — |
| Compose and Helm install, upgrade, private CA | partial | yes | yes | — | — |
| Several hub replicas and failover | yes | no | no | #74, #129 | t_f03a18a2, t_ac2c14c7 |
| Background maintenance | yes | partial | partial | #130 | t_1ab4ec1a |
| Measured load of a large company | no | no | no | #217 | t_bc079ba4 |
| User and operator guide | yes | yes | no | #311 | t_99824fc3 |

## ADR-0047 rows

| Row | Kumonren | Issue | Card |
|---|---|---|---|
| 1 parallel calls within one limit | partial: tested at the reservation level | #313 | t_5f2d128d |
| 2 crash between send and settle | yes | — | — |
| 3 approval deadline and re-check | partial: not tested for MCP calls | #313 | t_5f2d128d |
| 4 rights of a worker | no | #69 | t_c11f4d77 |
| 5 sandbox without keys and network | yes | — | — |
| 6 only schema fields reach the model | yes, for MCP results | — | — |
| 7 restored copy rejects old grants | yes | — | — |
| 8 next step within 30 seconds | no: not measured | #312 | t_9e859acb |

## Other open work towards the goal

#40 (t_53bc97c5) removes prototype leftovers and #274 (t_0ea63124) shortens CI. Pilot #73 (t_5222e3d3) is a separate step.

## Not taken

Change a line here by a decision of the owner, then open an issue.

- Hosted cloud, managed models, prepaid credits, vendor-run deployments: Kumonren is self-hosted.
- Many tenants in one installation and custom roles: one installation serves one company.
- Passwords, social sign-in and SAML: the company provider signs people in.
- Cloud sandbox providers and machine pools, Windows hosts: two drivers and a connected machine (#290) cover the need.
- Other consumer messengers: the matrix lists the chat channels.
- Client-side custom tools and a TypeScript SDK: an application offers tools as an MCP server and uses the OpenAPI file.
- Image generation, browser and computer use: outside both products' default set.
- Product theming and an in-app assistant that clicks the interface.
- Backlog #75 offline install, #76 heavy compute, #77 knowledge layer, #78 experiment log, #131 conversation branches, #132 advisor model: neither product has them as a feature that Kumonren lacks, so the goal does not need them.
