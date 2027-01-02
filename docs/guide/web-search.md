# Web search

Agents search the web and read pages through an MCP server, so every call is in the journal and follows the [MCP approval rules](approvals.md).

A page can tell a model to carry what it knows into an address, and whoever runs that host then receives it. By default the agent still opens an address that no person or server has shown, also in the **Full** and **Yolo** modes, and the [action log](action-log.md) keeps `mcp.new_address` with the call. The entry does not hold the address and does not stop anything: it only says which call to look at.

In **Limited**, or when [your settings](person.md#approvals) ask about sending, you are asked first. Where the installation, the team or the card asks about sending (for example `KUMONREN_AUTONOMY=reversible`), such an address is refused.

To refuse it everywhere, in personal, team and key-paid conversations and in every mode, set `KUMONREN_REFUSE_NEW_ADDRESSES=true` (`hub.refuseNewAddresses` in Helm). It is off by default. Neither choice changes which hosts the network lets a server reach. A tool that already asks a person before each call shows them the address, and their yes opens it.

## The default on one computer

A fresh `up.sh` or `kumonren install` starts your own [SearXNG](#searxng-your-own) with its proxy and configures it in the hub. When agents use it, search queries go through the local SearXNG and its proxy to external search engines; page reads go through the proxy to the requested public sites. No key is required. The installer waits for the services to be ready, but does not check that the search engines answer; they may limit or refuse requests. If the services do not start, nothing is published: run the installer again.

To opt out before the first install or while setup is still pending, use the command for your installation:

```sh
KUMONREN_WEB_SEARCH=off ./deploy/compose/up.sh
KUMONREN_WEB_SEARCH=off kumonren install
```

If you pipe `install.sh` into `sh`, pass the opt-out to `sh`, not to `curl`:

```sh
curl -fsSL https://github.com/i-Hun/kumonren/releases/latest/download/install.sh |
  KUMONREN_WEB_SEARCH=off sh
```

Before first run you can also set `KUMONREN_WEB_SEARCH=off` in `deploy/compose/.env` for `up.sh` or in `~/.kumonren/.env` for `kumonren install`. The saved opt-out carries over to retries. It skips automatic setup; it does not turn off an already-configured server. Existing installations without a setup marker, updates, the chart and team setup do not enroll automatically.

Running `up.sh` again, or `kumonren install` of the same release, starts the services of a configured SearXNG if they are stopped. It does not change the MCP server: one that you switched off stays off. `web.sh off` is remembered, and later runs leave the services stopped.

A pending marker means setup has not been recorded as complete, not that Exa is available or that `web` is off. The installer leaves existing MCP servers alone, even when they are off.

To switch an existing `web` server off, use the hub's MCP server settings or run `hub server off local company web`. With a Compose checkout you can also run:

```sh
./deploy/compose/web.sh off
```

## Manual Exa

With [Exa](https://exa.ai), search queries and requested page URLs are sent to Exa, a third party. In Kubernetes, set `mcp.enabled` first. To choose Exa manually, publish [exa.json](../../deploy/compose/web/exa.json) and switch it on:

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
