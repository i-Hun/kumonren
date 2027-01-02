# Run Kumonren

## Commands and settings

Hub commands:

```sh
# one computer
hub() { docker compose --project-directory deploy/compose exec -T hub /app/entrypoint.sh run "$@"; }
# Kubernetes
hub() { kubectl --namespace kumonren exec -i deploy/kumonren-hub -c hub -- /app/entrypoint.sh run "$@"; }
```

Settings: [values.yaml](../../deploy/helm/kumonren/values.yaml). Secrets: also [Vault or OpenBao](secrets.md).

| | One computer | Kubernetes |
|---|---|---|
| Where | `deploy/compose/.env` | Secret `kumonren` (`kumonren.env`) and chart values (`kumonren.yaml`) |
| Apply | `./deploy/compose/up.sh` | `helm upgrade` as [installed](install.md#in-kubernetes); after a change of the Secret `kubectl --namespace kumonren rollout restart deployment/kumonren-hub` |

## Sign-in

Without company sign-in, `KUMONREN_TOKEN` grants local-user access. Otherwise register a confidential OIDC client with redirect URI `https://HOST/auth/callback`, apply these settings, and sign in first as the designated administrator.

| `.env` | Chart | |
|---|---|---|
| `KUMONREN_OIDC_ISSUER` | `hub.signIn.issuer` | provider's issuer |
| `KUMONREN_OIDC_CLIENT_ID` | `hub.signIn.clientId` | |
| `KUMONREN_OIDC_CLIENT_SECRET` | same name in Secret | |
| `KUMONREN_PUBLIC_URL` | `hub.signIn.publicUrl` | `https://HOST`, no path |
| `KUMONREN_GRANT_SECRET` | same name in Secret | 32+ random bytes (`openssl rand -hex 32`) |
| `KUMONREN_FIRST_ADMINISTRATOR` | `hub.signIn.firstAdministrator` | your provider subject (claim `sub`) |
| `KUMONREN_ADMISSION` | `hub.signIn.admission` | `everybody` whom the provider knows, or `approval` |

Keycloak, Entra ID, Okta, Google, GitLab, Dex, AD/SAML bridges work.

[Interface language packs](interface-language-pack.md).

## People and teams

Manage `/app/people` ([roles](emergency.md#operators-and-auditors)), `/app/teams`, or:

```sh
hub people                          # ids, names, state
hub enable PERSON_ID                # admit or readmit
hub disable PERSON_ID               # revoke access and roles
hub erase PERSON_ID                 # delete content for good
hub administrator PERSON_ID         # first administrator only
hub team ADMIN_ID TEAM PERSON_ID    # add member, create team
hub emergency on                    # emergency.md
hub audit                           # action log
```

## Models

Replace Compose's stand-in with Anthropic, OpenAI or an OpenAI-compatible server:

| Setting | |
|---|---|
| `KUMONREN_MODEL_URL`, `KUMONREN_MODEL_KEY` | endpoint as the hub reaches it, key |
| `KUMONREN_MODEL_FORMAT` | [optional](model-providers.md#how-a-provider-is-asked) |
| `KUMONREN_MODEL` | model name |
| `KUMONREN_MODEL_PROFILE` | `free`: strong model; `guided`: weaker or local |
| `KUMONREN_CONTEXT_TOKENS`, `KUMONREN_MAX_OUTPUT_TOKENS`, `KUMONREN_MODEL_TIMEOUT_SECONDS` | context, longest answer, its seconds |
| `KUMONREN_INPUT_PRICE`, `KUMONREN_OUTPUT_PRICE` | microdollars per million tokens |
| `KUMONREN_PRICE_VERSION` | price name; change with prices |
| `KUMONREN_MODEL_IMAGE_TOKENS` | for images |
| `KUMONREN_REASONING_EFFORT` | optional, such as `low` |

[Compose model gateways](../../deploy/compose/models.yaml) and Helm `modelGateway` support other providers and key pools. Entries sharing `model_name` rotate, skipping spent keys. [ChatGPT plans](chatgpt-plan.md), [web providers](model-providers.md) and [Helm model settings](../../deploy/helm/kumonren/values.yaml) cover multiple models and caching.
Images, video: `KUMONREN_IMAGE_GENERATION_*`, `KUMONREN_VIDEO_GENERATION_*`, `KUMONREN_VIDEO_ANALYSIS_*`. Dictation, read-aloud and Calls: [voice providers](mattermost-calls.md#voice-providers).

[Trace export to a Collector or Langfuse](trace-export.md).

## Tools of MCP servers

In Kubernetes set `mcp.enabled` for tools.

Company servers: **Tool servers** (`/app/mcp-servers`) or shell:

```sh
hub server read https://mcp.example/mcp > server.json
# Remove unwanted tools.
hub server publish PERSON_ID SCOPE NAME /dev/stdin < server.json
hub server on PERSON_ID SCOPE NAME
hub server list
```

- Per-tool `"show_error_text": true`: fresh-only model diagnostics (20,000 bytes; default false); replay unchanged.
- `PERSON_ID`: `local` without company sign-in, else an id from `hub people`. `SCOPE`: `company`, `team/NAME` or `personal/PERSON_ID`.
- One key for everybody: `hub server key PERSON_ID SCOPE NAME HEADER /dev/stdin`, or Vault. Reading a server with a key: `hub server read URL HEADER FILE`.
- Personal credentials: [Your accounts](person.md#your-accounts). The hub discovers sign-in from the server URL, if it can. Airflow: `mcp.airflow` in [values.yaml](../../deploy/helm/kumonren/values.yaml).
- Private CAs for MCP servers or their sign-in providers: Compose `KUMONREN_MCP_AUTHORITIES` (PEM path); Helm `mcp.authorities` (ConfigMap with PEM certificates under `ca.crt`). Restart the hub after changes.
- [Web search](web-search.md): SearXNG or Exa.

### Autonomy

[Personal settings](person.md#approvals) default to **Full**. `KUMONREN_AUTONOMY` (`hub.autonomy` in Helm) defaults to `full`: no installation ceiling.

Installation-only `critical` asks even in **Yolo** for `ask_alone` tools, keyed DELETE, own-machine commands and browser sign-in. Ordinary messages and team result checks are unchanged. `reversible` adds messages and other irreversible actions; `read` adds reversible changes. [Team/card limits](agent-limits.md) and named approvers still apply.

## Chat, memory and programs

- Configure bots, one per kind, in [Helm](../../deploy/helm/kumonren/values.yaml) or [Compose](../../deploy/compose/compose.yaml): Mattermost, Slack, Telegram, Discord, Microsoft Teams or WhatsApp. Approval buttons need Slack interactivity; Mattermost must reach the hub.
- Set shared chats, files (Slack `files:read`) and card approval in `/app/mattermost`. Telegram: disable BotFather privacy (`/setprivacy`) and re-add the bot to groups.
- Mattermost calls: [live voice](mattermost-calls.md).
- [Memory search](memory.md): opt in to semantic recall, switch engines or erase old banks.
- Programs use keys or MCP.

[Quarantine a faulty agent](quarantine.md).

## Commands and files of agents

Allow [sandbox hosts](sandbox-hosts.md) with `SANDBOX_HOSTS` (`.env`) or `launcher.hosts` (chart). The `.env` that Compose setup creates allows code and package hosts; data can leave through them; empty the list to close. [Keyed requests](keyed-requests.md) require a grant. Check refusals:

```sh
docker compose --project-directory deploy/compose logs launcher    # Compose
kubectl --namespace kumonren logs -l app.kubernetes.io/component=launcher --tail=-1    # Kubernetes
```

## Limits and spend

Amounts in microdollars ($0.000001). Person/team limits can reset daily or monthly (UTC).

| Setting | Limits |
|---|---|
| `KUMONREN_BUDGET_MICRO`, `KUMONREN_DAY_BUDGET_MICRO` | all-time spending (never resets; Setup can only lower it), daily spending (resets 00:00 UTC) |
| `KUMONREN_TURN_LIMIT_MICRO` | turn cost |
| `KUMONREN_TURN_REQUEST_LIMIT` | model requests per turn |

Unset/empty `KUMONREN_DAY_BUDGET_MICRO`: no daily limit (Helm, team setup). Only requests made while set count. Without `.env`, `up.sh` and `install.sh` set $1,000/day and practically unlimited all-time spending. Restore keeps backed-up limits.

**Spend** page, or:

```sh
hub spend                            # by person, team, key and model
hub spend turns
hub limit person PERSON_ID 5000000   # never resets; `none` removes
hub limit team TEAM 20000000 month   # or `day`
hub limits
```

`hub spend` counts unknown outcomes at their maximum, unbilled ones not. Once confirmed, run `hub settle REQUEST_ID MODEL INPUT_TOKENS OUTPUT_TOKENS COST_MICRO`.

## Backup

Rehearse [backup and restore](../BACKUP.md) before launch. Save `.env` or `kumonren.env`, `kumonren.yaml` separately.

## Upgrade

**Compose:** If `.env` still sets `KUMONREN_BUDGET_MICRO=20000000` and Setup saved a higher all-time budget, upgrading restores the $20 ceiling until you raise it in `.env` and recreate the hub.

**Before 0110**, scale unfenced hub Deployments to zero; await termination before Helm migrates. After election, upgrade or restore offline from backup (losing later writes); never roll back to builds bypassing epoch checks.

**Before 0118 or 0169**, stop all hubs: old ones bypass new limits and change chat records. `helm rollback` cannot undo migrations: restore. Number links with no messages or messages from two chats become `unknown`: relink.

Incompatible hubs stop and explain why.

1. [Back up](../BACKUP.md#make-one), then `git pull`.
2. Compose ([team installs](team-upgrade.md)): `docker compose --project-directory deploy/compose stop hub` (HA: `stop hub hub-a hub-b`), check `ps` shows no hub, then `./deploy/compose/up.sh`.
3. Kubernetes ([several hubs](replicas.md#upgrade): no stop): `kubectl -n kumonren scale deploy/kumonren-hub --replicas=0`, `kubectl -n kumonren wait --for=delete pod -l app.kubernetes.io/component=hub`, [build and push](install.md#in-kubernetes) a new `TAG`, update `kumonren.yaml`, repeat `helm template`, [apply `deploy/admission`](install.md#in-kubernetes), `helm upgrade`. Keep the Secret.

Migration is automatic. From before configurable autonomy? Set `read` to keep approvals.

Then check an old conversation, follow-up, settings.

## Troubleshooting

Logs: `docker compose --project-directory deploy/compose logs hub` (or `engine`, `launcher`), `kubectl --namespace kumonren logs deploy/kumonren-hub -c hub`.

| Symptom | Remedy |
|---|---|
| `hub did not start: NAME is not set`, `has an invalid value` or `is too low` | Correct, apply. |
| `helm upgrade` fails | Check `kubectl --namespace kumonren logs job/kumonren-migrate` or the new hub's `migrate` logs. |
| Card: `model_not_selected` | [Choose a model](task-evidence.md#choose-a-model). |
| `model_unavailable` | Check model name, key, URL, access. |
| `model_no_answer` | Check provider, timeout. |
| `budget_exhausted` | Either budget: await the next UTC day, raise `KUMONREN_DAY_BUDGET_MICRO` or `KUMONREN_BUDGET_MICRO`. |
| `person_limit_reached`, `team_limit_reached` | `hub limits`, raise or remove it. |
| `turn_limit_reached`, `turn_request_limit_reached` | Raise the turn limit or shrink the task. |
| Files answer `try_again` | Check S3 availability. |
| `no_sandbox` for a file | Check `launcher.enabled`. |
| Tools gone after restore | Check servers, run `hub server on`, and reconnect personal accounts. |