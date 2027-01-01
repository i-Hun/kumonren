# Web search

Agents search the web and read pages through an MCP server, so every call is in the journal and follows the [MCP approval rules](approvals.md). A new Compose installation has web search on, through [Exa](https://exa.ai). An existing one, the chart and a team setup have it off; the personal agent gets instructions to explain how to enable it.

## Exa, the default

[Exa](https://exa.ai) is a search service of another company, which sees every query and every address that is read. It needs no key and none of the three services of SearXNG. Without a key it answers within limits of its own and refuses some addresses of hosting providers; the agent then reads that the server refused, with the HTTP status.

On one computer `up.sh` switches it on when it creates `.env`, and `kumonren install` when it installs. To install with search off, set `KUMONREN_WEB_SEARCH=off` for that first run. To keep queries from Exa later, switch the server `web` off on the Connections page, or:

```sh
./deploy/compose/web.sh off   # exa switches it on again
```

In Kubernetes set `mcp.enabled` and publish [exa.json](../../deploy/compose/web/exa.json). For a release `kumonren`:

```sh
hub server publish local company web /dev/stdin < deploy/compose/web/exa.json
hub server on local company web
```

`hub` is as in [operator.md](operator.md). With company sign-in, take an id from `hub people` in place of `local`. With a key of Exa the limits are those of your plan:

```sh
hub server key local company web x-api-key /dev/stdin < exa.key
```

## SearXNG, your own

Needs no key and no money, and no one company sees every query: it is an MCP server, the search engine [SearXNG](https://github.com/searxng/searxng) and a proxy that is their only way out. It takes the place of Exa under the same name, `web`. If Exa has a key, run `hub server forget-key local company web` first, or the agent is told that the key of the server cannot be used.

On one computer:

```sh
./deploy/compose/web.sh on    # off takes it away again
```

In Kubernetes, add `SEARXNG_SECRET` (a random value) to the Secret, set `webSearch.enabled` and `mcp.enabled`, upgrade, and publish the server. For a release `kumonren`:

```sh
kubectl --namespace kumonren get configmap kumonren-web-search -o 'jsonpath={.data.server\.json}' |
  kubectl --namespace kumonren exec -i deployment/kumonren-hub -c hub -- /app/entrypoint.sh run server publish local company web /dev/stdin
kubectl --namespace kumonren exec deployment/kumonren-hub -c hub -- /app/entrypoint.sh run server on local company web
```

With company sign-in, take an id from `hub people` in place of `local`.

The search engines are `webSearch.engines` in [values.yaml](../../deploy/helm/kumonren/values.yaml), on one computer [searxng.yml](../../deploy/compose/web/searxng.yml). `webSearch.hosts` and [hosts.yaml](../../deploy/compose/web/hosts.yaml) narrow where requests may go. In Kubernetes they go to ports 80 and 443 only.
