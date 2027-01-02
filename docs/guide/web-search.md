# Web search

Agents search the web and read pages through an MCP server, so every call is in the journal and follows the [MCP approval rules](approvals.md).

## SearXNG, the default

Needs no key and no money, and no one company sees every query. It is an MCP server, the search engine [SearXNG](https://github.com/searxng/searxng) and a proxy that is their only way out. The queries go to public search engines, and a page that is read is fetched from its site.

A fresh `up.sh` or `kumonren install` switches it on, and later starts bring it back. On one computer with a checkout, this switches it on for an older installation, or off:

```sh
./deploy/compose/web.sh on    # off takes it away again
```

Without a checkout, `hub server off local company web` switches it off. To opt out before the first install or while setup is still pending:

```sh
KUMONREN_WEB_SEARCH=off ./deploy/compose/up.sh
KUMONREN_WEB_SEARCH=off kumonren install
```

If you pipe `install.sh` into `sh`, pass the opt-out to `sh`, not to `curl`:

```sh
curl -fsSL https://github.com/i-Hun/kumonren/releases/latest/download/install.sh |
  KUMONREN_WEB_SEARCH=off sh
```

Before the first run you can also set `KUMONREN_WEB_SEARCH=off` in `deploy/compose/.env` for `up.sh` or in `~/.kumonren/.env` for `kumonren install`. The saved choice carries over to retries. An installation that was there before, an update, the chart and a team setup stay as they are. A setup also leaves existing MCP servers alone, even ones that are off.

In Kubernetes, add `SEARXNG_SECRET` (a random value) to the Secret, set `webSearch.enabled` and `mcp.enabled`, upgrade, and publish the server. For a release `kumonren`:

```sh
kubectl --namespace kumonren get configmap kumonren-web-search -o 'jsonpath={.data.server\.json}' |
  kubectl --namespace kumonren exec -i deployment/kumonren-hub -c hub -- /app/entrypoint.sh run server publish local company web /dev/stdin
kubectl --namespace kumonren exec deployment/kumonren-hub -c hub -- /app/entrypoint.sh run server on local company web
```

With company sign-in, take an id from `hub people` in place of `local`.

The search engines are `webSearch.engines` in [values.yaml](../../deploy/helm/kumonren/values.yaml), on one computer [searxng.yml](../../deploy/compose/web/searxng.yml). `webSearch.hosts` and [hosts.yaml](../../deploy/compose/web/hosts.yaml) narrow where requests may go. In Kubernetes they go to ports 80 and 443 only.

## Exa

[Exa](https://exa.ai) is a search service of another company, which sees every query and every address that is read. It takes the place of SearXNG under the same name, `web`, and needs none of the three services.

Publish [exa.json](../../deploy/compose/web/exa.json) (in Kubernetes also `.data.exa\.json` of the ConfigMap above) and switch it on:

```sh
hub server publish local company web /dev/stdin < deploy/compose/web/exa.json
hub server on local company web
```

`hub` is as in [operator.md](operator.md). With a key of Exa the limits are those of your plan:

```sh
hub server key local company web x-api-key /dev/stdin < exa.key
```

Without a key Exa answers within limits of its own and refuses some addresses of hosting providers. To go back to SearXNG, run `hub server forget-key local company web` first, or the agent is told that the key of the server cannot be used.
