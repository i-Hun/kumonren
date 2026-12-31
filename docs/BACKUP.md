# Backup and restore

[deploy/backup](../deploy/backup) backs up conversations and files locally without downtime. Encrypt the disk and keep an offsite copy.

## What is copied

| In `KUMONREN_BACKUP_DIR/<UTC time>/` | |
|---|---|
| `db.dump` | Hub database without the memory index |
| `objects/`, `objects.txt` | Files and images, from S3. Stored once |
| `rights.tsv` | Roles, shared skills, disabled people, deletions |
| `disks/<sandbox>.tar` | `/sandbox` of each personal agent and open card |
| `config.env` | Compose only: settings from a fixed list. Others are only named |
| `manifest` | Times and checksums, written last. Without it there is no backup |

**Not copied**, so keep these:

- secrets: the keys for S3, the model, sign-in, grants (a new one works), chat, Hindsight, and the `send` address;
- `KUMONREN_MCP_SECRET` from the time of the backup, or both keys if it was taken during rotation;
- in Compose, any grant files in `KUMONREN_SANDBOX_GRANTS_DIR`;
- in Kubernetes, the values file, Secrets and ConfigMaps;
- one-time team sandboxes and OpenShell or Kubernetes sandbox state. The launcher makes new sandboxes with new credentials;
- a file that its owner may not read. The backup names it.

## Make one

`backup.sh` needs GNU tools and curl 8; Kubernetes also needs kubectl, Helm and jq. It reads running sandboxes live. It wakes stopped sandboxes, then stops them again, possibly interrupting concurrent commands. Compose cron:

```
KUMONREN_PLATFORM=compose
KUMONREN_BACKUP_DIR=/srv/kumonren-backups
KUMONREN_BACKUP_KEEP=96
*/15 * * * * /opt/kumonren/deploy/backup/backup.sh full
*/5  * * * * /opt/kumonren/deploy/backup/backup.sh rights
```

For Kubernetes set `KUMONREN_PLATFORM=kubernetes`, `KUMONREN_CONTEXT` (of kubectl), `KUMONREN_NAMESPACE` and `KUMONREN_RELEASE`. It must reach your S3 server.

`full` keeps the newest `KUMONREN_BACKUP_KEEP` backups. `rights` only refreshes `KUMONREN_BACKUP_DIR/rights.tsv`. Watch the exit status: one disk that cannot be copied fails the backup.

Targets: lose at most 15 minutes, recover within 4 hours. Monitor the reported full backup time: this schedule requires under 15 minutes. Rehearse with real disks.

## Restore

`restore.sh` also needs Python 3. Restore into a clean installation running the backup's code or newer. Use an empty database, no existing sandboxes and an [empty S3 destination](guide/object-storage.md#backup-and-restore-scope).

**Compose.** Move the old `deploy/compose/.env` away, run `docker compose --profile web down --volumes`, and as root remove the containers of sandboxes and `/var/lib/kumonren-openshell`. Write the secrets that were not copied into a new `.env`; the restore names a missing one. It makes the other secrets itself.

**Kubernetes.** Prepare the namespace, database, storage, admission policy, ConfigMaps, [store accounts](guide/secrets.md#restore) and a Secret with **new** random values. Keep `KUMONREN_MCP_SECRET` if set, but no old tokens. Set `KUMONREN_VALUES` to your values file.

```sh
deploy/backup/restore.sh /srv/kumonren-backups/20270115T101500Z \
  --rights /srv/kumonren-backups/rights.tsv
```

Restore checks the backup, loads, migrates and secures the database, restores objects and disks, then starts services. On failure remove the incomplete installation and retry with a clean destination.

Kubernetes restores one hub with Helm `--wait` (explicit zero stays zero). To return to HA, reapply the original values **without `--wait`**:

```sh
helm upgrade "$KUMONREN_RELEASE" deploy/helm/kumonren --kube-context "$KUMONREN_CONTEXT" \
  --namespace "$KUMONREN_NAMESPACE" --reset-values --values "$KUMONREN_VALUES"
```

Verify [one Ready leader behind the Service and running, unready standbys](guide/install.md#in-kubernetes).

## What a restore ends

- Browser sessions, company sign-ins and background grants.
- User, engine, launcher and turn tokens; program keys and addresses.
- [Machine registrations and selections](guide/machines.md#register-and-select).
- Triggers: paused.
- Website sign-ins: store them again.
- Open or unused approvals; every chat link and link code: link again.
- Every MCP server: off, as it may have been switched off since. Check its old text and key, then `server on`. People connect their accounts again.
- Unfinished turns and queued messages: they fail with `restored`. The agent's ready and running cards: blocked; unsent card messages are dropped. Check what was done, then ask again or unblock.
- Memory index: rebuilt.
- Content deleted since the backup.
- Rights that the newer `rights.tsv` no longer holds. The restore gives no new ones.
- Retirement, stricter autonomy and withheld keys from newer rights files.

**Limit:** Changes after export are unknown. Older files omit these protections, older releases refuse withheld keys; `--without-rights` compares nothing. Check settings before admitting users.

## Two moments

The disks are copied after the database, so they may be newer:

- A file from that gap comes back, though no conversation mentions it.
- A disk whose session is not in the database is not restored. The restore names it.
- A session without a copied disk starts with an empty one. The restore names it too.
- What was written after the backup is lost.
