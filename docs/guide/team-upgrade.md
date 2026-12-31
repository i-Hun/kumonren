# Upgrade a Compose team install

A [team install](team-setup.md) runs under its own project name with its own files. The commands of [the operator guide](operator.md#upgrade) select another project and find nothing to stop, so use these after backup and `git pull`, with your project name and output directory.

`team-up.sh` starts the version that `KUMONREN_VERSION` in `compose.env` names, and neither `git pull` nor a new release bundle changes it. Set it there to the new tag first. Then have those images on the machine: preload the ones that `team-up.sh --images my-team "$HOME/kumonren-team"` lists, or put `--pull` before the project name in the last command below.

```sh
team() {
  docker compose --project-name my-team --project-directory deploy/compose \
    --env-file "$HOME/kumonren-team/compose.env" \
    -f deploy/compose/compose.yaml -f deploy/compose/team.yaml "$@"
}
team stop hub
team ps   # must show no hub
deploy/compose/team-up.sh my-team "$HOME/kumonren-team"
```

`ps` also lists PostgreSQL and other services. Start the new version only once no hub is among them: a hub that still runs changes chat records while the new one migrates them. In a release bundle, use its own paths and `team-up.sh`.
