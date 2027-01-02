# Upgrade a Compose team install

A [team install](team-setup.md) runs under its own project name with its own files. The commands of [the operator guide](operator.md#upgrade) select another project and find nothing to stop. So name yours first, for Docker Compose and the backup scripts alike, in the directory of the checkout:

```sh
export COMPOSE_PROJECT_NAME=my-team COMPOSE_ENV_FILES="$HOME/kumonren-team/compose.env"
export COMPOSE_FILE="$PWD/deploy/compose/compose.yaml:$PWD/deploy/compose/team.yaml"
export KUMONREN_PLATFORM=compose KUMONREN_BACKUP_DIR=/srv/kumonren-backups KUMONREN_BACKUP_KEEP=10
```

A release bundle has the same files without `deploy/compose/` and `deploy/`: `compose.yaml`, `team.yaml`, `team-up.sh` and `backup/`.

Back up and restore with a checkout or bundle whose backup scripts know these variables: older ones work on the installation of `up.sh` only. If the version you run now is older, run both the backup and the restore scripts from the new one, by their path there.

## Back up, then upgrade

**Budget:** If your `.env` (`compose.env` for team installs) still sets `KUMONREN_BUDGET_MICRO=20000000` and Setup saved a higher all-time budget, upgrading restores the $20 ceiling until you raise it in `compose.env` and recreate the hub.

1. Make a [backup](../BACKUP.md) of the running version and see that both commands succeed:

   ```sh
   deploy/backup/backup.sh full && deploy/backup/backup.sh rights
   ```

2. `git pull`, or unpack the new bundle beside the old one and set `COMPOSE_FILE` again there. Note the old commit or keep the old bundle, and keep its images.
3. `team-up.sh` starts the version that `KUMONREN_VERSION` in `compose.env` names, and neither `git pull` nor a new bundle changes it. Set it there to the new tag. Then have those images on the machine: preload the ones that `team-up.sh --images my-team "$HOME/kumonren-team"` lists, or put `--pull` before the project name in the last command.
4. Start the new version only once no hub runs: one that still does changes chat records while the new one migrates them.

   ```sh
   docker compose stop hub
   docker compose ps   # must show no hub, other services may run
   deploy/compose/team-up.sh my-team "$HOME/kumonren-team"
   ```

**Upgrading to 0.3.0:** Upgrade the CLI alongside the hub, then reload open tabs.

Conversation turns now return `step_count` instead of `steps`. Fetch up to 200 steps per page with `GET /api/v1/turns/{turn_id}/steps`. Pass the latest `next` as `after` while `more` is true and on each subsequent live refresh. When a late result arrives, replace the step with the same `number`.

## Return to the old version

Nothing undoes a migration, so the old version starts on the data of the backup. **What was written after the backup is lost**, and a restore [ends sessions and more](../BACKUP.md#what-a-restore-ends).

1. Go back to the old commit or bundle, set `COMPOSE_FILE` again there, and set `KUMONREN_VERSION` in `compose.env` to the old tag. With your own S3 server also name [an empty place](object-storage.md#backup-and-restore-scope). Check that the old images are still here:

   ```sh
   docker image inspect --format '{{.Id}}' $(deploy/compose/team-up.sh --images my-team "$HOME/kumonren-team")
   ```

2. Remove the installation with its data, and every sandbox of this computer. A personal installation here shares them and the directory of OpenShell:

   ```sh
   docker compose --profile web down --volumes
   docker ps --all --quiet --filter label=openshell.ai/sandbox-name | xargs -r docker rm --force
   docker volume ls --quiet --filter label=openshell.ai/sandbox-namespace=kumonren | xargs -r docker volume rm
   sudo rm -rf /var/lib/kumonren-openshell
   ```

3. Take the old random secrets out of `compose.env`, the restore makes new ones. Everything else stays. Then restore, with the directory that `backup.sh full` named:

   ```sh
   ENV="$COMPOSE_ENV_FILES"
   cp -p "$ENV" "$ENV.old"
   sed -i -E '/^(POSTGRES_PASSWORD|KUMONREN_GARAGE_KEY|LAUNCHER_TOKEN|SEARXNG_SECRET|KUMONREN_(TOKEN|ENGINE_TOKEN|TURN_KEY|TURN_KEY_OTHER|MCP_SESSION_KEY|WEBHOOK_SECRET|LITELLM_KEY))=/d' "$ENV"
   deploy/backup/restore.sh "$KUMONREN_BACKUP_DIR/20270115T101500Z" --rights "$KUMONREN_BACKUP_DIR/rights.tsv"
   ```

Afterwards delete `compose.env.old`. On a new server, do the same with your copy of the output directory and without step 2.
