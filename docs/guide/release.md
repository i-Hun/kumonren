# Release

A tag `vX.Y.Z` starts [the release workflow](../../.github/workflows/release.yml). It publishes six linux/amd64 images, `ghcr.io/i-hun/kumonren-{hub,engine,launcher,cli,migrate,sandbox}:X.Y.Z`. The chart `oci://ghcr.io/i-hun/charts/kumonren` references five of them, not the CLI. The GitHub release also carries the personal installer: `install.sh`, `version`, `kumonren-compose.tar.gz` and its `.sha256` file. A published version cannot be taken back reliably, so rehearse first.

## Steps

1. In a pull request, set `version` and `appVersion` of [Chart.yaml](../../deploy/helm/kumonren/Chart.yaml) to `X.Y.Z`. The workflow stops if `appVersion` and the tag differ.
2. On the merged commit, run the Compose and kind scripts that the [README](../../README.md#run-it) lists.
3. Rehearse, below. Record the exact commit SHA you rehearsed.
4. Before creating the tag, verify the fetch and push URLs for `origin` and the pinned public root as described in [Public history checks](../../CONTRIBUTING.md#public-history-checks). Fetch public `origin/main` and verify it has that single root. Require `git --no-replace-objects merge-base --is-ancestor COMMIT refs/remotes/origin/main` to succeed for the rehearsed SHA. Stop if you cannot verify any of these checks. Only then run `git tag vX.Y.Z COMMIT && git push origin refs/tags/vX.Y.Z`.
5. Read the run in the Actions tab. Check that `helm show values oci://ghcr.io/i-hun/charts/kumonren --version X.Y.Z` names the five chart images for this version and that the installer assets are on the release. Update the README version once it is published.

## Rehearse without publishing

Run this on Linux in a clean checkout, with Docker and Helm. It builds all six images without the source label, checks and packages the chart, and builds the installer assets and verifies their archive checksum. It neither publishes nor installs anything. It changes `values.yaml`, so discard the checkout afterwards.

```sh
(
set -e
VERSION=X.Y.Z
REGISTRY=ghcr.io/i-hun
out=$(mktemp -d)
app_version=$(helm show chart deploy/helm/kumonren | sed -n 's/^appVersion: *//p' | tr -d '"')
test "$app_version" = "$VERSION"
for app in hub engine launcher cli; do
  docker build --platform linux/amd64 -f deploy/app.Dockerfile --build-arg "APP=$app" -t "$REGISTRY/kumonren-$app:$VERSION" .
done
for part in migrate sandbox; do
  docker build --platform linux/amd64 -f "deploy/$part.Dockerfile" -t "$REGISTRY/kumonren-$part:$VERSION" .
done
for part in hub engine launcher migrate sandbox; do
  sed -i "s#^  $part: kumonren-$part:dev\$#  $part: $REGISTRY/kumonren-$part:$VERSION#" deploy/helm/kumonren/values.yaml
  grep -qxF "  $part: $REGISTRY/kumonren-$part:$VERSION" deploy/helm/kumonren/values.yaml
done
helm lint --strict deploy/helm/kumonren
helm package deploy/helm/kumonren --version "$VERSION" --app-version "$VERSION" --destination "$out"
deploy/install/bundle.sh "$VERSION" "$out/install"
(
  cd "$out/install"
  sha256sum -c kumonren-compose.tar.gz.sha256
  test "$(cat version)" = "$VERSION"
  sh -n install.sh
)
printf 'Artifacts: %s\n' "$out"
)
```
