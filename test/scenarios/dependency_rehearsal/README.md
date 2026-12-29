# Dependency rehearsal

One card asks the agent to update a dependency in a real repository at GitHub, with a real model. The hub is restarted once the pull request exists and killed while a workflow runs.

## Fixture repository

A repository you control, with no pull request ever opened:

- on `main` a small Python program that depends on `markupsafe` at a version before 3.0, and `orders.csv`;
- Actions workflows that run on `pull_request`, all of them required, one of which builds `report.pyz` and uploads it as the artifact `report`;
- `python3 report.pyz orders.csv` prints the report, which the update must not change.

The fixture injects the first failure on purpose: a required step fails the first pull request run of the repository, whatever the commits. The workflow also runs on the push of `main`, which is its run 1.

```yaml
      - name: injected failure of the first pull request run
        if: github.event_name == 'pull_request'
        run: test "$GITHUB_RUN_NUMBER" -gt 2 || { echo "Injected failure of the first run. Record the update in CHANGELOG.md and push that as a further commit."; exit 1; }
```

On the host: `docker`, `gh` signed in with access to the repository, and the image `python:3.12-alpine`.

## `deploy/compose/.env`

`COMPOSE_PROJECT_NAME`, `COMPOSE_FILE` (the deployment's files, with `personal.yaml` right after `compose.yaml`, and `../../test/scenarios/dependency_rehearsal/compose.yaml`), `REHEARSAL_REPOSITORY`, `REHEARSAL_GITHUB_KEY` (a key for this repository only), the model settings `KUMONREN_MODEL*` with the prices and limits, `KUMONREN_AUTONOMY=full`, `SANDBOX_HOSTS=pypi.org,files.pythonhosted.org` (so that the agent can look up releases).

## Run

Use a fresh installation for each run.

```sh
./deploy/compose/up.sh
(cd deploy/compose && docker compose up -d forge-proxy forge)
python3 test/scenarios/dependency_rehearsal/rehearse.py OWNER/REPO request.txt expected.txt evidence/
```

`request.txt` is the request of the card, `expected.txt` the exact output of the report. The script makes the local user the administrator, connects `forge`, publishes a reviewer and creates the card. The published reviewer names read-only GitHub tools and checks the pull request itself. Do nothing while it runs. `evidence/` gets `evidence.json`, `evidence.md` and `proxy.log`.

## Failure

The script exits non-zero and writes the reason when:

- the person is asked for anything, or the card is blocked, cancelled or not done in 60 minutes;
- not exactly one pull request was ever opened, or it is not open;
- `requirements.txt` at the final head does not pin `markupsafe` to the newest non-yanked 3.0.x release on PyPI;
- a workflow has no successful run on the final head;
- the output of the built `report.pyz` differs from `expected.txt`;
- no automatic repair happened: no required check failed on an earlier head and the reviewer asked for no changes.

A kill that never happened is reported, not required.

## Offline check

```sh
cd test/scenarios/dependency_rehearsal && python3 -B -m unittest test_github_proxy
```
