# Install Kumonren

Install from your checkout. CI runs the `run=` blocks with [guide.py](../../scripts/guide.py).

```sh
git clone https://github.com/i-Hun/kumonren && cd kumonren
```

A first install answers from a stand-in model. To use a real one, see [Models](operator.md#models) and [media](media-models.md).

## On one computer

You need Docker 28 with Compose, on Linux 6.2 or newer.

```sh run=compose
./deploy/compose/up.sh      # builds and starts everything, writes secrets to deploy/compose/.env
./deploy/compose/smoke.sh   # sends messages and checks the answers
```

Open <http://127.0.0.1:4000/app/> and sign in with `KUMONREN_TOKEN` of `deploy/compose/.env`. The hub listens on this computer only.

Without a model of your own this is a demo that compares two reports and has no memory. Put a [model](operator.md#models) into `deploy/compose/.env` and run `up.sh` again: it is then your personal agent.

## Object storage

Use [an S3 bucket or a directory in an existing one](object-storage.md).

## Two hubs and synchronous PostgreSQL

Use a fresh checkout with no `deploy/compose/.env`, unused volumes and free ports. Do not add this overlay to a running installation. In `deploy/compose`:

```sh
(umask 077; set -C; printf '%s\n' COMPOSE_PROJECT_NAME=kumonren-ha COMPOSE_FILE=compose.yaml:ha.yaml >.env)
./up.sh
docker compose exec postgres-standby sh /ha/synchronous.sh
```

Keep `.env` with the volumes. `hub` now forwards HTTP and gateway TLS to both members. Use `hub-a` instead of `hub` for operator commands. Do not combine this layout with single-hub backup scripts or other overlays. Both members need the same keys. A lost election session stops that hub; the other takes over without an operator.

PostgreSQL waits for replay on `postgres-standby`. Losing it blocks commits: restore replication, never turn off the wait. To replace a failed primary, with the standby healthy, Docker available and both volumes accessible, stop other Compose operations and run `sh ha-failover.sh` (needs jq). It stops traffic, fences and retires the old data directory, promotes the standby, swaps volume roles in `.env` and rebuilds the follower before restarting service. Allow disk space for the retired copy. If interrupted, keep traffic stopped and inspect both volumes before continuing. Never boot a retired primary. This protects neither the host nor shared storage. See [backup and restore](../BACKUP.md) for recovery beyond a standby.

Check [upgrade and rollback restrictions](operator.md#upgrade) first. `DATABASE_URL` must support persistent sessions or the hub needs `DATABASE_DIRECT_URL` to the same primary for election, notifications and Oban. In Helm add it to the release Secret.

In the address write `#`, `%`, `@`, `:`, `/` or `?` of a login as `%` and two hex digits. The hub uses TLS with `?sslmode=require`, `verify-ca` or `verify-full` (the verify modes trust the system authorities; `prefer` means `require`) and none when `sslmode` is unset, `disable` or `allow`; other requests for TLS are refused.

## In Kubernetes

You need:

- Kubernetes 1.32 or newer, with a network plugin that enforces NetworkPolicy. Only the kubelet can limit the processes of a sandbox, with `podPidsLimit`;
- rights of a cluster administrator for sandbox admission, or [a restricted namespace](#in-a-restricted-namespace) without sandboxes;
- an empty PostgreSQL 18 database, and [an S3 bucket or a directory in an existing one](object-storage.md);
- an OpenAI-compatible model endpoint and a registry that the cluster can pull from;
- Docker, kubectl, Helm, jq and OpenSSL on your computer.

Say where everything is. Prices are [microdollars per million tokens](operator.md#limits-and-spend); the two limits are in microdollars.

```sh
export NAMESPACE=kumonren REPO=registry.example/kumonren TAG="$(git rev-parse --short=12 HEAD)"
export DATABASE_URL=postgres://USER:PASSWORD@HOST:5432/DATABASE
export KUMONREN_S3_URL=https://s3.example KUMONREN_S3_REGION=REGION KUMONREN_S3_BUCKET=BUCKET
export KUMONREN_S3_ACCESS_KEY=KEY KUMONREN_S3_SECRET_KEY=SECRET
export KUMONREN_MODEL_URL=https://models.example/v1 KUMONREN_MODEL_KEY=KEY KUMONREN_MODEL=NAME
export KUMONREN_INPUT_PRICE=1000000 KUMONREN_OUTPUT_PRICE=1000000
export KUMONREN_CONTEXT_TOKENS=200000 KUMONREN_MAX_OUTPUT_TOKENS=8000
export KUMONREN_BUDGET_MICRO=100000000 KUMONREN_TURN_LIMIT_MICRO=5000000
```

Build the images:

```sh run=build
for app in hub engine launcher; do
  docker build -f deploy/app.Dockerfile --build-arg "APP=$app" \
    --secret id=HEXPM_READ_API_KEY,env=HEXPM_READ_API_KEY -t "$REPO/$app:$TAG" .
done
for part in migrate sandbox; do
  docker build -f "deploy/$part.Dockerfile" -t "$REPO/$part:$TAG" .
done
```

Push them:

```sh
for part in hub engine launcher migrate sandbox; do docker push "$REPO/$part:$TAG"; done
```

Make the namespace, the secret and your values. `kumonren.env` and `kumonren.yaml` are your installation: keep both, and keep the first as secret as a password. [values.yaml](../../deploy/helm/kumonren/values.yaml) explains every key, and what to add for a registry with a password.

```sh run=kubernetes
kubectl create namespace "$NAMESPACE"
kubectl label namespace "$NAMESPACE" pod-security.kubernetes.io/enforce=restricted

(
  umask 077
  cat > kumonren.env <<EOF
DATABASE_URL=$DATABASE_URL
KUMONREN_TOKEN=$(openssl rand -hex 32)
KUMONREN_ENGINE_TOKEN=$(openssl rand -hex 32)
KUMONREN_TURN_KEY=$(openssl rand -hex 32)
LAUNCHER_TOKEN=$(openssl rand -hex 32)
KUMONREN_MCP_SECRET=$(openssl rand -hex 32)
KUMONREN_MCP_SESSION_KEY=$(openssl rand -hex 32)
KUMONREN_S3_URL=$KUMONREN_S3_URL
KUMONREN_S3_REGION=$KUMONREN_S3_REGION
KUMONREN_S3_BUCKET=$KUMONREN_S3_BUCKET
KUMONREN_S3_PREFIX=${KUMONREN_S3_PREFIX:-}
KUMONREN_S3_ACCESS_KEY=$KUMONREN_S3_ACCESS_KEY
KUMONREN_S3_SECRET_KEY=$KUMONREN_S3_SECRET_KEY
KUMONREN_MODEL_URL=$KUMONREN_MODEL_URL
KUMONREN_MODEL_KEY=$KUMONREN_MODEL_KEY
KUMONREN_MODEL=$KUMONREN_MODEL
KUMONREN_MODEL_PROFILE=free
KUMONREN_MODEL_TIMEOUT_SECONDS=120
KUMONREN_PRICE_VERSION=1
KUMONREN_INPUT_PRICE=$KUMONREN_INPUT_PRICE
KUMONREN_OUTPUT_PRICE=$KUMONREN_OUTPUT_PRICE
KUMONREN_CONTEXT_TOKENS=$KUMONREN_CONTEXT_TOKENS
KUMONREN_MAX_OUTPUT_TOKENS=$KUMONREN_MAX_OUTPUT_TOKENS
KUMONREN_BUDGET_MICRO=$KUMONREN_BUDGET_MICRO
KUMONREN_TURN_LIMIT_MICRO=$KUMONREN_TURN_LIMIT_MICRO
KUMONREN_TURN_REQUEST_LIMIT=1000
EOF
)
kubectl --namespace "$NAMESPACE" create secret generic kumonren --from-env-file=kumonren.env

cat > kumonren.yaml <<EOF
images:
  hub: $REPO/hub:$TAG
  engine: $REPO/engine:$TAG
  launcher: $REPO/launcher:$TAG
  migrate: $REPO/migrate:$TAG
  sandbox: $REPO/sandbox:$TAG
launcher:
  enabled: true   # commands and files; agents of teams need it
mcp:
  enabled: true   # tools of MCP servers
EOF
```

Install the [admission policy](../../deploy/dev.example.yaml) of the sandboxes first, then the chart, then check the policy. It also keeps the launcher from running commands in, changing or deleting pods and disks that are no sandboxes. Apply `deploy/admission` again on every upgrade; until then the old rules stay. For gVisor or Kata set `launcher.sandbox.runtimeClassName`:

```sh run=kubernetes
helm template kumonren deploy/admission --namespace "$NAMESPACE" \
  --kube-version "$(kubectl version -o json | jq -r .serverVersion.gitVersion)" \
  -f deploy/helm/kumonren/values.yaml -f kumonren.yaml | kubectl apply -f -
ready() {
  kubectl get validatingadmissionpolicy "sandbox.$NAMESPACE.kumonren" -o json |
    jq -e '.status.observedGeneration == .metadata.generation
      and (.status.typeChecking.expressionWarnings | length) == 0' >/dev/null
}
for _ in $(seq 30); do ready && break; sleep 2; done
ready
helm upgrade --install kumonren deploy/helm/kumonren --namespace "$NAMESPACE" -f kumonren.yaml --wait --timeout 10m
deploy/admission/check.sh "$(kubectl config current-context)" "$NAMESPACE" kumonren
```

For upgrades without downtime use [several replicas](replicas.md).

In a second terminal:

```sh
kubectl --namespace "$NAMESPACE" port-forward service/kumonren-hub 4000:4000
```

Check it. The message costs one call of the model:

```sh run=check
KUMONREN_URL=http://127.0.0.1:4000 \
  KUMONREN_TOKEN="$(sed -n 's/^KUMONREN_TOKEN=//p' kumonren.env)" deploy/smoke.sh
```

Open <http://127.0.0.1:4000/app/> and sign in with that token. For people of a company, put your ingress with TLS in front of the service `kumonren-hub` and set up [sign-in](operator.md#sign-in).

## In a restricted namespace

Use this **instead of** the sandbox installation above, in a new release. The personal agent can answer and use hub tools, but cannot run commands or work with sandbox files. No team agents, launcher, sandbox proxy, MCP, web search, bundled model gateway or Prometheus Operator resources. Do not install `deploy/admission`. The chart creates only the hub and engine Deployments and the hub Service. Neither pod needs a Kubernetes API token.

Ask the administrator for:

- A dedicated namespace on Kubernetes 1.32 or newer with restricted Pod Security, room for rolling updates, DNS and network access to PostgreSQL 18, S3 and the model endpoint described above. Supply a separate empty database with migration rights and [an S3 bucket or directory](object-storage.md).
- The `kumonren` Secret from [values.yaml](../../deploy/helm/kumonren/values.yaml), including `KUMONREN_MODEL_URL`. Omit the launcher and MCP keys. Put only image references for hub, engine and migrate and any pull Secret names in `kumonren.yaml`. The images must be available to the nodes.
- A RoleBinding to the [installer Role](../../deploy/kind/restricted-role.yaml) in that namespace. Helm 3 stores release history in Secrets and lists ReplicaSets to wait for readiness. Trust the installer with **all Secrets in this namespace**. It needs no cluster role, Job, RBAC or direct pod access. Arrange access to the hub Service separately; the Role does not grant port forwarding or logs.

Use kubectl and Helm 3 with the same context and identity. Before each install or upgrade, check permissions and apply [restricted.yaml](../../deploy/helm/restricted.yaml) **last**:

```sh
deploy/helm/preflight.sh "$NAMESPACE" &&
helm upgrade --install kumonren deploy/helm/kumonren -n "$NAMESPACE" \
  -f kumonren.yaml -f deploy/helm/restricted.yaml --wait --timeout 10m
```

Preflight checks authorization only, not credentials, quota or connectivity. The `migrate` init container runs before the hub. Keep `--wait` for one hub; ask the administrator for migration logs or the [multi-hub checks](#in-kubernetes). Check [upgrade and rollback restrictions](operator.md#upgrade) first. For a compatible single-hub revision, run `helm history kumonren -n "$NAMESPACE"` then `helm rollback kumonren REVISION -n "$NAMESPACE" --wait --timeout 10m`. This does not undo migrations.

To repeat the check in the throwaway cluster after `deploy/kind/up.sh`, run `deploy/kind/restricted-smoke.sh` with Helm 3, kubectl, jq, yq v4 and curl. It creates and removes its own namespace.
