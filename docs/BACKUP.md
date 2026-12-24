# Backup and restore

The scripts are in [deploy/backup](../deploy/backup). A backup is a directory on the computer of the operator: no object storage ([ADR-0052](adr/0052-no-object-storage-yet.md)). Nothing stops for it. Encrypt that disk and copy it to another place: it holds conversations and the files of people.

## What is copied

| In `KUMOREN_BACKUP_DIR/<UTC time>/` | |
|---|---|
| `db.dump` | The database of the hub |
| `rights.tsv` | Roles, shared skills and disabled people |
| `disks/<sandbox>.tar` | `/sandbox` of each personal agent |
| `config.env` | Compose only: settings from a fixed list. Others are only named |
| `manifest` | Times and checksums, written last. Without it there is no backup |

**Not copied**, so keep these yourself:

- secrets: the key of the model, of sign-in, of grants (a new one works), of Mattermost, the address of `send`;
- `KUMOREN_MCP_SECRET`. A restore needs the one of that time, both if taken during a [change](adr/0063-keys-of-persons.md): it opens the keys of MCP servers;
- in Kubernetes the values file, its Secret and ConfigMaps;
- one-time sandboxes of teams, and what OpenShell or Kubernetes know about a sandbox. The launcher makes sandboxes anew, so no old credential of one survives;
- a file that its owner may not read. The backup names it.

A WAL archive is your choice; these scripts use none.

## Make one

`backup.sh` needs GNU tools and curl, in Kubernetes also kubectl, Helm and jq. It wakes a stopped sandbox to read its disk and stops it again, which may interrupt a command that comes meanwhile. A running one is read as it is. For Compose, in cron:

```
KUMOREN_PLATFORM=compose
KUMOREN_BACKUP_DIR=/srv/kumoren-backups
KUMOREN_BACKUP_KEEP=96
*/15 * * * * /opt/kumoren/deploy/backup/backup.sh full
*/5  * * * * /opt/kumoren/deploy/backup/backup.sh rights
```

For Kubernetes set `KUMOREN_PLATFORM=kubernetes`, `KUMOREN_CONTEXT` (of kubectl), `KUMOREN_NAMESPACE` and `KUMOREN_RELEASE`.

`full` keeps the newest `KUMOREN_BACKUP_KEEP` backups. `rights` only refreshes `KUMOREN_BACKUP_DIR/rights.tsv`. Watch the exit status: a disk that cannot be copied fails the whole backup, and older ones stay.

The targets are those of [ADR-0029](adr/0029-backup-and-restore-topology.md): lose at most 15 minutes, be back within 4 hours. The schedule gives the first only while a full backup takes less than 15 minutes, so watch the time it prints. CI destroys and restores a small installation in Compose and in kind, prints the seconds and fails above 4 hours. Your disks take longer: rehearse with a real backup.

## Restore

Only into a clean installation, with the code of the backup or newer. The scripts refuse a database in use and sandboxes that exist.

**Compose.** Move the old `deploy/compose/.env` away, run `docker compose down --volumes`, and as root remove the containers of sandboxes and `/var/lib/kumoren-openshell`. Write the secrets that were not copied into a new `.env`; the restore names a missing one. It makes the other secrets itself.

**Kubernetes.** Make the namespace, an empty database, the admission policy, your ConfigMaps and a Secret with **new** random values. Never take the old tokens, only a `KUMOREN_MCP_SECRET` if you had one. Set `KUMOREN_VALUES` to your values file.

```sh
deploy/backup/restore.sh /srv/kumoren-backups/20270115T101500Z \
  --rights /srv/kumoren-backups/rights.tsv
```

It checks the backup, loads and migrates the database, makes it safe, restores the disks, then starts the hub and engine. After a failure remove the new installation and begin again.

## What a restore ends

- Browser sessions, company sign-ins and background grants.
- Tokens of the user, engine, launcher and turns.
- Approvals, open or not used yet, and every link and link code of Mattermost: link again.
- Every MCP server: it is off, because it may have been switched off since. Look at its old text and key, then switch it on with `server on`. People connect their accounts again.
- Unfinished turns and queued messages: they fail with `restored`. Nothing is sent again. Check what was done, then ask again.
- Rights that the newer `rights.tsv` no longer holds. The restore gives no new ones.

**The limit:** nobody can know a right that was taken away after the last `rights.tsv`, or anything that was with `--without-rights`. Check the roles before you let people in.

## Two moments

The disks are copied after the database, so they may be newer:

- A file from that gap comes back, though no conversation mentions it.
- A disk whose session is not in the database is not restored. The restore names it.
- A session without a copied disk starts with an empty one. The restore names it too.
- What was written after the backup is lost.
