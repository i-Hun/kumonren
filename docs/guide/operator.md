# Run Kumonren

## Commands and settings

Run commands in the hub:

```sh
# one computer
hub() { docker compose --project-directory deploy/compose exec -T hub /app/entrypoint.sh run "$@"; }
# Kubernetes
hub() { kubectl --namespace kumonren exec -i deploy/kumonren-hub -c hub -- /app/entrypoint.sh run "$@"; }
```

Settings: [values.yaml](../../deploy/helm/kumonren/values.yaml).

| | One computer | Kubernetes |
|---|---|---|
| Where | `deploy/compose/.env` | Secret `kumonren` (`kumonren.env`) and chart values (`kumonren.yaml`) |
| Apply | `./deploy/compose/up.sh` | `helm upgrade` as [installed](install.md#in-kubernetes); after a change of the Secret also `kubectl --namespace kumonren rollout restart deployment/kumonren-hub` |

## Sign-in

Without company sign-in, `KUMONREN_TOKEN` grants access as the local user. For company sign-in, register a confidential OIDC client with redirect URI `https://HOST/auth/callback`, apply these settings, and sign in first as the designated administrator.

| `.env` | Chart | |
|---|---|---|
| `KUMONREN_OIDC_ISSUER` | `hub.signIn.issuer` | the issuer of the provider |
| `KUMONREN_OIDC_CLIENT_ID` | `hub.signIn.clientId` | |
| `KUMONREN_OIDC_CLIENT_SECRET` | the same name in the Secret | |
| `KUMONREN_PUBLIC_URL` | `hub.signIn.publicUrl` | `https://HOST`, without a path |
| `KUMONREN_GRANT_SECRET` | the same name in the Secret | 32 random bytes or more (`openssl rand -hex 32`) |
| `KUMONREN_FIRST_ADMINISTRATOR` | `hub.signIn.firstAdministrator` | your subject (claim `sub`) at the provider |
| `KUMONREN_ADMISSION` | `hub.signIn.admission` | `everybody` whom the provider knows, or `approval` |

Use an OIDC issuer (Keycloak, Entra ID, Okta, Google, GitLab or Dex) or an OIDC bridge to Active Directory or SAML.

## People and teams

Administrators manage `/app/people` and `/app/teams`, or run:

```sh
hub people                          # ids, names, state
hub enable PERSON_ID                # admit or readmit
hub disable PERSON_ID               # revoke access and roles
hub erase PERSON_ID                 # permanently delete content
hub administrator PERSON_ID         # set first administrator only
hub team ADMIN_ID TEAM PERSON_ID    # add member; create team if needed
hub audit                           # action log
```

## Models

Replace the Compose stand-in with an OpenAI-compatible model endpoint:

| Setting | |
|---|---|
| `KUMONREN_MODEL_URL`, `KUMONREN_MODEL_KEY` | the endpoint, as the hub reaches it, and its key |
| `KUMONREN_MODEL` | the name of the model |
| `KUMONREN_MODEL_PROFILE` | `free` for a strong model, `guided` for a weaker or local one |
| `KUMONREN_CONTEXT_TOKENS`, `KUMONREN_MAX_OUTPUT_TOKENS` | its context and its longest answer |
| `KUMONREN_INPUT_PRICE`, `KUMONREN_OUTPUT_PRICE` | microdollars per million tokens |
| `KUMONREN_PRICE_VERSION` | a name for these prices; give it a new one when they change |
| `KUMONREN_MODEL_IMAGE_TOKENS` | set it if the model takes images |
| `KUMONREN_REASONING_EFFORT` | how hard it thinks, such as `low`; optional |

[Compose model gateways](../../deploy/compose/models.yaml) and Helm `modelGateway` support other formats and key pools. Entries sharing `model_name` rotate, skipping exhausted keys. See also [ChatGPT plans](chatgpt-plan.md) and [Helm model settings](../../deploy/helm/kumonren/values.yaml) for multiple models, caching and timeouts.
Image and video providers use `KUMONREN_IMAGE_GENERATION_*`, `KUMONREN_VIDEO_GENERATION_*`, and `KUMONREN_VIDEO_ANALYSIS_*`.

See [voice provider settings](mattermost-calls.md#voice-providers) for dictation, read-aloud, and Calls.

[Trace export to a Collector or Langfuse](trace-export.md).

## Tools of MCP servers

Agents get tools from published MCP servers. On one computer the gateway runs already; in Kubernetes set `mcp.enabled`.

Company servers are managed on **Tool servers** (`/app/mcp-servers`), or with a shell:

```sh
hub server read https://mcp.example/mcp > server.json   # its tools, as the server names them
# Remove from server.json what agents must not have.
hub server publish PERSON_ID SCOPE NAME /dev/stdin < server.json
hub server on PERSON_ID SCOPE NAME
hub server list
```

- `PERSON_ID`: `local` without company sign-in, else an id from `hub people`. `SCOPE`: `company`, `team/NAME` or `personal/PERSON_ID`.
- For a personal server managed by an [agent distribution](agent-distribution.md#what-is-installed), `server on` additionally needs `--reviewed SHA256` from the approved preview. `server off` is unchanged.
- One key for everybody: `hub server key PERSON_ID SCOPE NAME HEADER /dev/stdin`, or Vault. Reading a server with a key: `hub server read URL HEADER FILE`.
- For personal credentials, use [Your accounts](person.md#your-accounts). The hub can discover sign-in from the server URL. For Airflow, see `mcp.airflow` in [values.yaml](../../deploy/helm/kumonren/values.yaml).
- For private certificate authorities used by MCP servers or their sign-in providers, set Compose `KUMONREN_MCP_AUTHORITIES` to the PEM path, or Helm `mcp.authorities` to a ConfigMap with PEM certificates under `ca.crt`. Restart the hub after changes.
- [Web search](web-search.md): SearXNG or Exa.

### Autonomy

[Personal settings](person.md#approvals) default to **Full**. Agents without personal settings, including team agents, do not ask by default.

Set the company limit with `KUMONREN_AUTONOMY` (`hub.autonomy` in Helm): `reversible` requires approval for irreversible actions, messages sent on someone's behalf, and commands on their computer; `read` also covers reversible changes. Named approvers still apply. Consider tighter limits for agents that read strangers' messages.

## Chat, memory and programs

- Configure one bot in [Helm](../../deploy/helm/kumonren/values.yaml) or [Compose](../../deploy/compose/compose.yaml): Mattermost, Slack, Telegram, Discord, Microsoft Teams or WhatsApp.
- Allow shared chats in `/app/mattermost`. For Telegram, disable BotFather privacy (`/setprivacy`) and re-add the bot to existing groups.
- For an existing Mattermost call, see [live voice](mattermost-calls.md).
- Memory searches by word outside the [demo](install.md#on-one-computer). For semantic search, configure [Compose memory](../../deploy/compose/memory.yaml), or run the Kubernetes memory servers and set `KUMONREN_HINDSIGHT_*` or `KUMONREN_MEMORY_ENGINE` in the Secret.
- Programs use keys or MCP.

[Quarantine a faulty agent](quarantine.md).

## Commands and files of agents

Allow sandbox hosts with `SANDBOX_HOSTS` (`.env`) or `launcher.hosts` (chart). Keyed requests require a grant. Check refusals:

```sh
docker compose --project-directory deploy/compose logs launcher    # one computer
kubectl --namespace kumonren logs deployment/kumonren-egress          # Kubernetes
```

## Limits and spend

Amounts are microdollars (one million per dollar). Limits can reset daily or monthly (UTC); installation budgets never reset.

| Setting | Limits |
|---|---|
| `KUMONREN_BUDGET_MICRO` | what the whole installation may spend |
| `KUMONREN_TURN_LIMIT_MICRO` | the cost of one turn |
| `KUMONREN_TURN_REQUEST_LIMIT` | the model requests of one turn |

The **Spend** page or `hub` shows and limits spend:

```sh
hub spend                            # by person, team, key and model
hub spend turns
hub limit person PERSON_ID 5000000   # never resets; `none` removes
hub limit team TEAM 20000000 month   # or `day`
hub limits
```

`hub spend` counts unknown outcomes at their maximum. Once the provider confirms the cost, run `hub settle REQUEST_ID MODEL INPUT_TOKENS OUTPUT_TOKENS COST_MICRO`.

## Backup

Rehearse [backup and restore](../BACKUP.md) before launch. Save `.env` or `kumonren.env` and `kumonren.yaml` separately.

## Upgrade

**Before 0110**, scale unfenced hub Deployments to zero and await termination before Helm's migration Job. After election, upgrade or restore a backup offline (losing later writes); never roll back to builds that bypass epoch checks.

**Before 0118**, stop old hubs before replacements. `Recreate` covers one Deployment and causes downtime. With resumed executors active, old hubs can bypass budgets and deadlines: do not roll back.

1. [Back up](../BACKUP.md#make-one), then `git pull`.
2. Compose: `docker compose --project-directory deploy/compose stop hub`, then `./deploy/compose/up.sh`.
3. Kubernetes: [build and push](install.md#in-kubernetes) a new `TAG`, update `kumonren.yaml`, repeat `helm template` and `helm upgrade`. Keep the Secret. Sandboxes cannot start between commands.

Migration is automatic. When upgrading from a version without configurable autonomy, set `read` to retain approval questions.

After upgrading, verify an existing conversation's replies and attachments, send a follow-up, and check personal settings.

## Troubleshooting

Logs: `docker compose --project-directory deploy/compose logs hub` (or `engine`, `launcher`), `kubectl --namespace kumonren logs pod/LEADER_NAME -c hub`.

| What you see | What to do |
|---|---|
| `hub did not start: NAME is not set`, `has an invalid value` or `is too low` | Correct that setting and apply. |
| `helm upgrade` fails | Check `kubectl --namespace kumonren logs job/kumonren-migrate` or the new hub's `migrate` logs ([restricted namespace](install.md#in-a-restricted-namespace)). |
| Card: `model_not_selected` | [Choose a model](task-evidence.md#choose-a-model). |
| `model_unavailable` | Check model name, key, URL, access. |
| `model_no_answer` | Check provider, timeout. |
| `budget_exhausted` | Raise `KUMONREN_BUDGET_MICRO`. |
| `person_limit_reached`, `team_limit_reached` | `hub limits`, then raise or remove the limit. |
| `turn_limit_reached`, `turn_request_limit_reached` | Raise the turn limit or give the agent a smaller task. |
| Files answer `try_again` | Check S3 availability. |
| `no_sandbox` for a file | Check `launcher.enabled`. |
| Tools gone after restore | Check servers, run `hub server on`, and reconnect personal accounts. |
