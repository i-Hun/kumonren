#!/bin/sh
# Run from the root of a clean merge candidate after independent review.
set -eu
for app in hub engine launcher cli; do
  (cd "apps/$app" && gleam build --warnings-as-errors)
done
(cd apps/cli && gleam run -- --help)
cd kumonren-ui
pnpm install --frozen-lockfile
pnpm build
test -s .output/public/index.html
