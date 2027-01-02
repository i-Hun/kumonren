# Backup and restore

[deploy/backup](../deploy/backup) backs up without downtime. Encrypt the disk, keep an offsite copy.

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
- the `ca.pem` of a team;
- in Compose, any grant files in `KUMONREN_SANDBOX_GRANTS_DIR`;
- in Kubernetes, the values file, Secrets and ConfigMaps;
- one-time team sandboxes and OpenShell or Kubernetes sandbox state, which the launcher remakes;
- files their owner may not read, which the backup names.

## Make one

`backup.sh` needs GNU tools and curl 8; Kubernetes also needs kubectl, Helm and jq. It reads running sandboxes live and wakes stopped ones briefly, perhaps interrupting commands. Compose cron:

```
KUMONREN_PLATFORM=compose
KUMONREN_BACKUP_DIR=/srv/kumonren-backups
KUMONREN_BACKUP_KEEP=96
*/15 * * * * /opt/kumonren/deploy/backup/backup.sh full
*/5  * * * * /opt/kumonren/deploy/backup/backup.sh rights
```

For a [team install](guide/team-upgrade.md) also set its `COMPOSE_PROJECT_NAME`, `COMPOSE_ENV_FILES` and `COMPOSE_FILE`, with absolute paths.

For Kubernetes set `KUMONREN_PLATFORM=kubernetes`, `KUMONREN_CONTEXT` (of kubectl), `KUMONREN_NAMESPACE` and `KUMONREN_RELEASE`. It must reach your S3 server.

`full` keeps `KUMONREN_BACKUP_KEEP` newest backups. `rights` refreshes `KUMONREN_BACKUP_DIR/rights.tsv`. Watch the exit status: one unreadable disk fails the backup.

Targets: lose under 15 minutes, recover within 4 hours; full backups take under 15 minutes. Rehearse with real disks.

## Restore

`restore.sh` also needs Python 3. Restore into a clean installation of the backup's code or newer: an empty database, no sandboxes and an [empty S3 destination](guide/object-storage.md#backup-and-restore-scope).

**Compose.** Move `deploy/compose/.env` away, run `docker compose --profile web down --volumes`, and as root remove the containers of sandboxes and `/var/lib/kumonren-openshell`. Write the uncopied secrets into a new `.env`; restore names missing ones and makes others. A team has [its own commands](guide/team-upgrade.md#return-to-the-old-version).

**Kubernetes.** Prepare the namespace, database, storage, admission policy, ConfigMaps, [store accounts](guide/secrets.md#restore) and a Secret with **new** random values. Keep `KUMONREN_MCP_SECRET` if set, but no old tokens. Set `KUMONREN_VALUES` to your values file.

```sh
deploy/backup/restore.sh /srv/kumonren-backups/20270115T101500Z \
  --rights /srv/kumonren-backups/rights.tsv
```

Restore checks the backup, loads and migrates the database, restores objects and disks, starts services. On failure remove what it made and retry.

## What a restore ends

- Browser sessions, company sign-ins and background grants.
- User, engine, launcher and turn tokens; program keys and addresses.
- Directory keys made in the web: [make new ones](guide/sign-in-settings.md#the-directory). The environment's stay.
- Sign-in providers added in the web: off. Check, turn on. That of the environment stays; without an administrator there, use the [emergency account](guide/emergency.md#use).
- Shared chat channels and threads for team output: add again. Mentions and card questions: dropped.
- [Machine registrations and selections](guide/machines.md#choose-the-machine).
- Triggers: paused.
- [Team switches for critical actions](guide/agent-limits.md#critical-actions-in-a-team): on.
- Website sign-ins.
- Open or unused approvals, chat links and link codes: link again.
- MCP servers: off. Check text and key, then `server on`. People connect accounts again.
- Unfinished turns and queued messages fail with `restored`. Ready and running agent cards: blocked; unsent card messages are dropped. Check, then ask again or unblock.
- Memory index: rebuilt.
- Content deleted since the backup.
- Rights that the newer `rights.tsv` no longer holds. The restore gives no new ones.
- From newer rights files: retirement, withheld keys, removed model providers, deleted memory; stricter autonomy, hosts, spending limits, approvals. Limits and approval rules removed since the backup stay. Approvers added to a rule are not restored, unless they replace all its people.

**Limit:** Changes after the export are unknown; older releases refuse newer files; `--without-rights` compares nothing. Older-release files compare no model providers, memory deletions, hosts, limits or approvals. Before admitting users check those, directory groups and chat bots.

## Two moments

The disks are copied after the database, so may be newer:

- A file from that gap returns without its conversation.
- A disk without a database session is not restored; a session without a disk gets an empty one. The restore names both.
- What was written after the backup is lost.
