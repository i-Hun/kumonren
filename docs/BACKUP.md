# Backup and restore

The scripts of [deploy/backup](../deploy/backup) copy into a directory on the computer of the operator. Nothing stops for it. Encrypt that disk and copy it to another place: it holds conversations and the files of people.

## What is copied

| In `KUMONREN_BACKUP_DIR/<UTC time>/` | |
|---|---|
| `db.dump` | Hub database without the memory index |
| `objects/`, `objects.txt` | Files and images, from [S3](adr/0071-large-bytes-in-s3.md). Stored once |
| `rights.tsv` | Roles, shared skills, disabled people, deletions |
| `disks/<sandbox>.tar` | `/sandbox` of each personal agent |
| `config.env` | Compose only: settings from a fixed list. Others are only named |
| `manifest` | Times and checksums, written last. Without it there is no backup |

**Not copied**, so keep these yourself:

- secrets: the keys for S3, the model, sign-in, grants (a new one works), the chat, Hindsight, and the `send` address;
- `KUMONREN_MCP_SECRET`. A restore needs the one of that time, or both amid a [change](adr/0063-keys-of-persons.md) for MCP keys;
- in Kubernetes the values file, its Secret and ConfigMaps;
- one-time sandboxes of teams, and what OpenShell or Kubernetes know about a sandbox. The launcher makes sandboxes anew, so no old credential of one survives;
- a file that its owner may not read. The backup names it.

## Make one

`backup.sh` needs GNU tools and curl 8, in Kubernetes also kubectl, Helm and jq. It wakes a stopped sandbox to read its disk and stops it again, which may interrupt a command that comes meanwhile. A running one is read as it is. For Compose, in cron:

```
KUMONREN_PLATFORM=compose
KUMONREN_BACKUP_DIR=/srv/kumonren-backups
KUMONREN_BACKUP_KEEP=96
*/15 * * * * /opt/kumonren/deploy/backup/backup.sh full
*/5  * * * * /opt/kumonren/deploy/backup/backup.sh rights
```

For Kubernetes set `KUMONREN_PLATFORM=kubernetes`, `KUMONREN_CONTEXT` (of kubectl), `KUMONREN_NAMESPACE` and `KUMONREN_RELEASE`. It must reach your S3 server.

`full` keeps the newest `KUMONREN_BACKUP_KEEP` backups. `rights` only refreshes `KUMONREN_BACKUP_DIR/rights.tsv`. Watch the exit status: one disk that cannot be copied fails the backup.

The targets are those of [ADR-0029](adr/0029-backup-and-restore-topology.md): lose at most 15 minutes, be back within 4 hours. The schedule gives the first only while a full backup takes less than 15 minutes, so watch the time it prints. Rehearse with a real backup: your disks take longer.

## Restore

Only into a clean installation, with the code of the backup or newer. The scripts refuse a database in use, a bucket with objects and sandboxes that exist.

**Compose.** Move the old `deploy/compose/.env` away, run `docker compose --profile web down --volumes`, and as root remove the containers of sandboxes and `/var/lib/kumonren-openshell`. Write the secrets that were not copied into a new `.env`; the restore names a missing one. It makes the other secrets itself.

**Kubernetes.** Make the namespace, an empty database, an empty bucket, the admission policy, your ConfigMaps and a Secret with **new** random values. Never take the old tokens, only a `KUMONREN_MCP_SECRET` if you had one. Set `KUMONREN_VALUES` to your values file.

```sh
deploy/backup/restore.sh /srv/kumonren-backups/20270115T101500Z \
  --rights /srv/kumonren-backups/rights.tsv
```

It checks the backup, loads and migrates the database, makes it safe, restores objects and disks, then starts the hub and engine. After a failure remove the new installation, empty its bucket and begin again.

## What a restore ends

- Browser sessions, company sign-ins and background grants.
- Tokens of the user, engine, launcher and turns; keys and addresses of programs.
- Triggers: paused.
- Open or unused approvals and every link and link code of the chat: link again.
- Every MCP server: it is off, because it may have been switched off since. Look at its old text and key, then switch it on with `server on`. People connect their accounts again.
- Unfinished turns and queued messages: they fail with `restored`. Check what was done, then ask again.
- Memory index: rebuilt.
- Content [deleted](adr/0103-deletion-and-retention.md) since the backup.
- Rights that the newer `rights.tsv` no longer holds. The restore gives no new ones.

**The limit:** nobody knows of a right taken away or content deleted after the last `rights.tsv`, nor with `--without-rights`. Check the roles before you let people in.

## Two moments

The disks are copied after the database, so they may be newer:

- A file from that gap comes back, though no conversation mentions it.
- A disk whose session is not in the database is not restored. The restore names it.
- A session without a copied disk starts with an empty one. The restore names it too.
- What was written after the backup is lost.
