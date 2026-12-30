# Secrets in Vault or OpenBao

The keys of the model, database, file storage, chat and sign-in can stay in HashiCorp Vault or OpenBao instead of a Secret or a file. Keys of MCP servers can stay there too.

## A place as a value

A setting whose value is `vault:PATH#FIELD` means what the store holds there:

```sh
KUMONREN_MODEL_KEY=vault:secret/data/kumonren/hub#model_key
```

It works for every secret of the hub, engine and launcher. Ports, limits and other plain settings stay in the environment.

- The hub, engine and launcher read places when they start, and each operator command reads them again. After you change a secret, restart. Keys of MCP servers are read at each call.
- A place that cannot be read stops the process. The log names the setting and the reason, never a value.
- Only the environment names a place. `vault:` typed in the web is plain text.
- Only version 2 of the key-value engine is supported. Passwords that the store itself makes and ends are not.

## Settings

| Setting | Meaning |
|---|---|
| `KUMONREN_VAULT_ADDR` | `https`, without a slash at the end; `http` only on the same computer |
| `KUMONREN_VAULT_TOKEN_FILE` | the token of the service account, or of the store |
| `KUMONREN_VAULT_ROLE` | the role for the service account; without it the file holds a token of the store |
| `KUMONREN_VAULT_AUTH_PATH` | where the store has Kubernetes authentication; `kubernetes` without it |
| `KUMONREN_VAULT_AUTHORITIES` | a PEM file with the certificate authority of your company |

With a role, the component exchanges the token of its service account at the [Kubernetes authentication](https://developer.hashicorp.com/vault/docs/auth/kubernetes) of the store, reads, and revokes the token of the store. A batch token cannot be revoked and ends by itself.

## In Kubernetes

Set `vault` in [values.yaml](../../deploy/helm/kumonren/values.yaml). Before the install, make the service accounts and the roles of the store. Each component has its own role, so that the engine cannot read the key of the model.

Some settings are read by two of them. Give each such setting a path of its own, so that sharing it gives away nothing else:

| Path | Holds | Read by the roles of |
|---|---|---|
| `kumonren/hub` | secrets of the hub alone | hub |
| `kumonren/engine` | `KUMONREN_ENGINE_TOKEN` | hub, engine |
| `kumonren/launcher` | `LAUNCHER_TOKEN` | hub, launcher |
| `kumonren/database` | `DATABASE_URL`, `DATABASE_DIRECT_URL` | hub, migrations |

The migrations use `vault.migrate.role`, and the role of the hub without it. The launcher signs in as `kumonren-launcher`, which the chart makes; the others as the accounts that you name.

```sh
kubectl --namespace kumonren create serviceaccount kumonren-engine
for path in engine; do
  echo "path \"secret/data/kumonren/$path\" { capabilities = [\"read\"] }"
done | vault policy write kumonren-engine -
vault write auth/kubernetes/role/kumonren-engine policies=kumonren-engine token_type=batch token_ttl=1m \
  bound_service_account_names=kumonren-engine bound_service_account_namespaces=kumonren
```

Make the same for the other roles, with the paths of the table: for the hub `hub engine launcher database`.

## Restore

A restore reads the address of the database in a temporary pod before anything is installed. Keep in the store, or make again before you restore:

- the service account of the migrations, or of the hub without a role for them;
- that role and its policy, which reads `kumonren/database`;
- the secrets of the time of the backup.

The restore stops if the address cannot be read.

The settings under `mcp.vault` of earlier charts are now `vault`. The chart refuses the old name.

Images made by others read only their environment: `KUMONREN_MCP_SESSION_KEY`, `SEARXNG_SECRET` and, with `modelGateway.enabled`, `KUMONREN_MODEL_KEY`, `KUMONREN_LITELLM_KEY` and the keys of the providers stay in the Secret. An operator of the platform, such as External Secrets, can fill it.

A start needs the store.
