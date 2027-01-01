# Secrets in Vault or OpenBao

The keys of the model, database, file storage, chat and sign-in can stay in HashiCorp Vault or OpenBao instead of a Secret or a file. Keys of MCP servers can stay there too.

## A place as a value

A setting whose value is `vault:PATH#FIELD` means what the store holds there:

```sh
KUMONREN_MODEL_KEY=vault:secret/data/kumonren/hub#model_key
```

It works for every secret of the hub, engine and launcher. Ports, limits and other plain settings stay in the environment.

- The hub, engine and launcher read places when they start, and each operator command reads them again. After you change a secret, restart. Keys of MCP servers are read at each call.
- Keep the address, region, bucket and keys of one S3 connection that are in the store in one secret. Only then are they of one rotation, and the hub and a backup refuse them otherwise. `KUMONREN_S3_DEFAULT_OLD_URL` is written out, never a place.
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
| `kumonren/hub` | secrets of the hub alone, `DATABASE_DIRECT_URL` among them | hub |
| `kumonren/engine` | `KUMONREN_ENGINE_TOKEN` | hub, engine |
| `kumonren/launcher` | `LAUNCHER_TOKEN` | hub, launcher |
| `kumonren/database` | `DATABASE_URL` | hub, migrations |

A Job of the migrations uses `vault.migrate.role`: give it `kumonren/database` alone. Without that role it signs in as the hub and may read all that the hub may. Migrations in an init container of the hub always sign in as the hub. The launcher signs in as `<release>-launcher`, which the chart makes; the others as the accounts that you name.

```sh
kubectl --namespace kumonren create serviceaccount kumonren-engine
for path in engine; do
  echo "path \"secret/data/kumonren/$path\" { capabilities = [\"read\"] }"
done | vault policy write kumonren-engine -
vault write auth/kubernetes/role/kumonren-engine policies=kumonren-engine token_type=batch token_ttl=1m \
  bound_service_account_names=kumonren-engine bound_service_account_namespaces=kumonren
```

Make the same for the other roles, with the paths of the table: for the hub `hub engine launcher database`.

## Change the sealing secret

`KUMONREN_MCP_SECRET` seals what the database keeps: keys of MCP servers and of model providers, client secrets of sign-in providers, website passwords, and the secrets that a personal installation stored in the web. Without it nothing opens them, so never overwrite it. `KUMONREN_MCP_SECRET_PREVIOUS` opens too and seals nothing. Make a new secret (`openssl rand -hex 32`), then [set and apply](operator.md#commands-and-settings) each step and wait until every hub runs with it:

| | `KUMONREN_MCP_SECRET` | `KUMONREN_MCP_SECRET_PREVIOUS` |
|---|---|---|
| 1. Every hub can open both. With a single hub, skip this | old | new |
| 2. Swap them: from now on the new one seals | new | old |
| 3. Run `hub server reseal`. Repeat until the answer has no `Left` | new | old |
| 4. Remove the previous one | new | |

- A line with `Left` names what the new secret does not open yet: it was in use, or neither secret opens it. Run the command again, then enter that key again.
- Do not run it while a hub still has the settings of step 1: that hub seals with the old secret.
- A request with a body that waits for a yes ([keyed requests](keyed-requests.md)) is not sealed again. Answer it before step 4, or have it asked again.
- Keep the old secret as long as the backups from before step 4. A [restore](../BACKUP.md#what-is-copied) needs the secret of its backup.

If the old secret is lost, enter everything again, limits and prices of the model too. The pages of model providers, sign-in and setup say what cannot be read. Keys of MCP servers and website passwords have no such page: `hub server reseal` names them with `Left`.

## Restore

A restore reads the address of the database in a temporary pod before anything is installed. That pod signs in as a Job of the migrations does. Keep in the store, or make again before you restore:

- the account, role and policy of the hub;
- with `vault.migrate.role`, also the account, role and policy of the migrations: the temporary pod uses them, and migrations in an init container use those of the hub;
- the values of the new installation: `DATABASE_URL` and `DATABASE_DIRECT_URL` name the new, empty database, and the tokens of the installation are new, also in the store. Only `KUMONREN_MCP_SECRET` stays that of the backup, as [Backup](../BACKUP.md#restore) says.

The restore stops if the address cannot be read.

The settings under `mcp.vault` of earlier charts are now `vault`. The chart refuses the old name.

Images made by others read only their environment: `KUMONREN_MCP_SESSION_KEY`, `SEARXNG_SECRET` and, with `modelGateway.enabled`, `KUMONREN_MODEL_KEY`, `KUMONREN_LITELLM_KEY` and the keys of the providers stay in the Secret. An operator of the platform, such as External Secrets, can fill it.

A start needs the store.
