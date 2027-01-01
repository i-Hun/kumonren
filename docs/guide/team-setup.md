# Set up a team from the terminal

`kumonren setup --team` writes deployment inputs to a **new directory** without an existing hub. It does not start services, pull images, or write to Kubernetes. Personal setup is unchanged.

## Choose the public address, sign-in and model

1. Choose the hub's HTTPS origin (no path), an OpenID Connect issuer, and a confidential authorization-code client. Register the **exact** printed redirect, normally `https://your-hub.example/auth/callback`; customize it with `KUMONREN_OIDC_CALLBACK_PATH`. The wizard checks issuer discovery and the advertised flow. An actual sign-in verifies the client secret and redirect registration.
2. Choose **email** or **subject** for the first administrator. For email, the configured issuer must include that email and `email_verified: true` in the signed ID token. An unverified address, a UserInfo address alone, or the first person to arrive does not confer administrator rights. For subject, use the exact `sub` from the intended person's actual sign-in to **that issuer and client** (a pairwise subject can differ between clients). The wizard does not obtain a subject or an ID token for you. Once one administrator is in place, this setting does not grant more administrator rights. For other people, choose `approval` to wait for an administrator or `everybody` to admit authenticated users automatically.
3. Supply an OpenAI-compatible base URL (for example, `https://models.example/v1`) and its key, if needed. Leave the model name blank to discover the gateway's `/models`; if discovery is not supported, select a name explicitly. The wizard makes a short `/chat/completions` request and checks the response and token counts; it does not claim that all production requests or tools will work. A deployable configuration requires a working model. Supply input/output prices in microdollars **per million tokens** and overall/per-turn limits in microdollars. The deployment manages the default model; admitted users can send work without setting up a model themselves.
4. A private model endpoint or identity provider is fine if both the terminal and the deployed hub can reach it. Provide `KUMONREN_CA_FILE` pointing to a PEM bundle of private CA certificates if necessary. The wizard and the hub keep normal certificate and hostname verification. HTTPS is required when sending a model key. For a keyless private gateway use the `none` setting; do not send a real key over HTTP. The optional public-address probe (`KUMONREN_SETUP_PUBLIC_PROBE=yes`) makes one HTTPS request to that origin to verify DNS and TLS. A response from a proxy does not prove the hub behind it is ready. Leave that check off when DNS or the proxy is not yet in place.
5. Choose no chat, Mattermost, Slack, or Telegram. The wizard writes settings only for the selected integration. It does not test the bot. See [chat](operator.md#chat-memory-and-programs) for provider-side setup.

From a checkout or release bundle:

```sh
kumonren setup --team --target compose --output "$HOME/kumonren-team"
kumonren setup check --output "$HOME/kumonren-team"
```

From source, run `gleam run -- setup ...` in `apps/cli`. The wrapper uses Docker host networking and a preloaded `kumonren-cli` image. Keep the bundle version (or `KUMONREN_VERSION`) and `KUMONREN_REGISTRY` or `KUMONREN_IMAGE_MIRROR` consistent. The installed wizard prompts for a host PEM path unless `KUMONREN_CA_FILE` is set; an empty value skips it.

### Non-interactive use

Add `--non-interactive`. For example, set the following non-secret values (replace all examples with your own); use a secret manager to provision the two readable files, not password strings on the command line:

```sh
export KUMONREN_PUBLIC_URL=https://team.example.test
export KUMONREN_OIDC_ISSUER=https://identity.example.test
export KUMONREN_OIDC_CLIENT_ID=kumonren
export KUMONREN_OIDC_CLIENT_SECRET_FILE="$HOME/secrets/oidc-client"
export KUMONREN_FIRST_ADMINISTRATOR_EMAIL=owner@example.test
export KUMONREN_ADMISSION=approval
export KUMONREN_MODEL_URL=https://model.example.test/v1
export KUMONREN_MODEL_KEY_FILE="$HOME/secrets/model-key"
export KUMONREN_INPUT_PRICE=1000000 KUMONREN_OUTPUT_PRICE=3000000
export KUMONREN_BUDGET_MICRO=10000000 KUMONREN_TURN_LIMIT_MICRO=100000
export KUMONREN_VERSION=YOUR_IMAGE_TAG
kumonren setup --team --non-interactive --target compose --output "$HOME/kumonren-team"
```

Use **either** a secret environment setting **or** its `_FILE` variant. For a keyless model omit both key settings. To identify the administrator by subject instead, set `KUMONREN_FIRST_ADMINISTRATOR` and leave `KUMONREN_FIRST_ADMINISTRATOR_EMAIL` unset. Use `--model` (or `KUMONREN_MODEL`) to choose a model without listing the catalog. `--chat none` is the default; the other choices take `KUMONREN_MATTERMOST_URL` and `KUMONREN_MATTERMOST_TOKEN`, `KUMONREN_SLACK_APP_TOKEN` and `KUMONREN_SLACK_BOT_TOKEN`, or `KUMONREN_TELEGRAM_TOKEN`. Each bot token accepts `_FILE` too. Never source or print the generated inputs; the output directory and credential files are owner-only. Keep them out of version control and transfer them securely.

For a shared [S3 bucket](object-storage.md), set `KUMONREN_S3_PREFIX` or enter a directory when prompted.

## Start on one server with Compose

Use a matching checkout or [release bundle](release.md). Direct your HTTPS proxy to `127.0.0.1:4000` (or `KUMONREN_PORT`), preserving the public host and scheme. Use a dedicated Docker host with persistent storage: OpenShell uses the host socket, data directory and port.

```sh
deploy/compose/team-up.sh --images my-team "$HOME/kumonren-team"
# Preload the exact images it lists, then start without registry access:
deploy/compose/team-up.sh my-team "$HOME/kumonren-team"
```

In a bundle, use its `team-up.sh`. Add `--pull` before the project name to fetch missing images. `KUMONREN_IMAGE_MIRROR` maps images (including OpenShell runtime images) to `MIRROR/SOURCE_REGISTRY/REPOSITORY`. Application images default to `MIRROR/ghcr.io/i-hun` with a mirror; `KUMONREN_REGISTRY` overrides that prefix. Mirror the exact tags and digests; there is no public fallback. See [upgrade](team-upgrade.md) for backups, upgrades and the way back. After startup, [verify sign-in](#complete-and-check-sign-in).

## Review Helm inputs, then install explicitly

Use `--target helm` instead of `--target compose`. Prepare a namespace, PostgreSQL, an S3 bucket or directory, and HTTPS ingress. The wizard needs `DATABASE_URL`, `KUMONREN_S3_URL`, `KUMONREN_S3_REGION`, `KUMONREN_S3_BUCKET`, `KUMONREN_S3_ACCESS_KEY` and `KUMONREN_S3_SECRET_KEY`; the database URL and S3 keys also accept `_FILE`. Set `DATABASE_DIRECT_URL` (or `_FILE`) if migrations need a direct connection instead of a connection pooler. The hub service is `<release>-hub` on port 4000. The generated chart is the basic hub and engine; sandbox execution and optional chart services require separately prepared infrastructure and images. See the [chart settings](../../deploy/helm/kumonren/values.yaml).

`values.json` contains no credentials. Provision the named Secret with `secret.json` (not encrypted) or your secret manager; `ca.json` carries the selected CA. Use the exact generated image references on every eligible node. If you enable other chart services, supply those image references too.

Only after choosing and reviewing the context and namespace:

```sh
OUT="$HOME/kumonren-team"
helm template my-team deploy/helm/kumonren --kube-version 1.32.0 \
  --namespace "$NAMESPACE" -f "$OUT/values.json" >/dev/null
kubectl --context "$CONTEXT" --namespace "$NAMESPACE" create -f "$OUT/secret.json"
if [ -f "$OUT/ca.json" ]; then
  kubectl --context "$CONTEXT" --namespace "$NAMESPACE" create -f "$OUT/ca.json"
fi
helm install my-team deploy/helm/kumonren --kube-context "$CONTEXT" \
  --namespace "$NAMESPACE" -f "$OUT/values.json" --wait
```

After startup, [verify sign-in](#complete-and-check-sign-in).

## Complete and check sign-in

Run the generated command in an interactive terminal, using the hub's public HTTPS origin:

```sh
kumonren setup verify --team https://your-hub.example
kumonren setup check
```

Open the printed URL, sign in as the designated administrator, and paste the verification code into the hidden prompt. Do not share it. `Verified: OpenID Connect sign-in` confirms success. The wrapper keeps the session in `team-client/client.json` under `KUMONREN_HOME` (default `~/.kumonren`), separate from personal login. For both commands, set `KUMONREN_CA_FILE` for private HTTPS; the browser must independently trust the hub and provider.

`setup check` is read-only: it reports what the wizard skipped or did not check, even after verification. Before deployment, use `kumonren setup check --output "$OUT"`. With `approval` admission, approve a teammate in People and have them send a message.

### Stand-in scenarios

These Linux scenarios need Docker's bridge network, OpenSSL and the pinned tools. They exercise terminal verification, real authorization-code sign-in and a model turn. Compose tests text without OpenShell; Helm uses a throwaway kind cluster with a private kubeconfig.

```sh
python3 test/scenarios/sign_in/team_setup_cli.py
python3 test/scenarios/sign_in/team_install.py compose --registry "$IMAGE_PREFIX" --version "$IMAGE_TAG"
python3 test/scenarios/sign_in/team_install.py helm --registry "$IMAGE_PREFIX" --version "$IMAGE_TAG" \
  --kind-node "$KIND_NODE_IMAGE"
```

Preload `kumonren-hub`, `kumonren-engine`, `kumonren-migrate` and the WireMock image in [the scenario](../../test/scenarios/sign_in/team_install.py). Compose also needs the PostgreSQL, Garage and OpenShell certificate-generator images from [its configuration](../../deploy/compose/compose.yaml). Compose uses the emitted port, not an ambient `KUMONREN_PORT`. If Docker's address pools are exhausted, add `--compose-network CIDR` with an unused, nonoverlapping IPv4 `/25`; the runner splits it into project-local `/28`s.

For Helm, also preload the kind node and `postgres:18-alpine` images. Application images run with pull policy `Never`. The node must be able to pull [the pinned Garage image](../../deploy/kind/garage.yaml) and [the PostgreSQL image](../../deploy/kind/postgres.yaml) if kind cannot import all platforms from the local cache.
