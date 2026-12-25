# Install Kumoren

These commands install the code of your checkout. CI runs the blocks marked `run=` in this page ([guide.py](../../scripts/guide.py)).

```sh
git clone https://github.com/i-Hun/kumoren && cd kumoren
```

A first install answers from a stand-in model. To use a real one, see [Models](operator.md#models).

## On one computer

You need Docker 28 with Compose, on Linux 6.2 or newer.

```sh run=compose
./deploy/compose/up.sh      # builds and starts everything, writes secrets to deploy/compose/.env
./deploy/compose/smoke.sh   # sends messages and checks the answers
```

Open <http://127.0.0.1:4000/app/> and sign in with `KUMOREN_TOKEN` of `deploy/compose/.env`. The hub listens on this computer only.

## In Kubernetes

You need:

- Kubernetes 1.32 or newer, with a network plugin that enforces NetworkPolicy. Only the kubelet can limit the processes of a sandbox, with `podPidsLimit`;
- rights of a cluster administrator, for the admission policy;
- an empty PostgreSQL 18 database, and an empty S3 bucket for Kumoren alone;
- an OpenAI-compatible model endpoint and a registry that the cluster can pull from;
- Docker, kubectl, Helm, jq and OpenSSL on your computer.

Say where everything is. Prices are [microdollars per million tokens](operator.md#limits-and-spend); the two limits are in microdollars.

```sh
export NAMESPACE=kumoren REPO=registry.example/kumoren TAG="$(git rev-parse --short=12 HEAD)"
export DATABASE_URL=postgres://USER:PASSWORD@HOST:5432/DATABASE
export KUMOREN_S3_URL=https://s3.example KUMOREN_S3_REGION=REGION KUMOREN_S3_BUCKET=BUCKET
export KUMOREN_S3_ACCESS_KEY=KEY KUMOREN_S3_SECRET_KEY=SECRET
export KUMOREN_MODEL_URL=https://models.example/v1 KUMOREN_MODEL_KEY=KEY KUMOREN_MODEL=NAME
export KUMOREN_INPUT_PRICE=1000000 KUMOREN_OUTPUT_PRICE=1000000
export KUMOREN_CONTEXT_TOKENS=200000 KUMOREN_MAX_OUTPUT_TOKENS=8000
export KUMOREN_BUDGET_MICRO=100000000 KUMOREN_TURN_LIMIT_MICRO=5000000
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

Make the namespace, the secret and your values. `kumoren.env` and `kumoren.yaml` are your installation: keep both, and keep the first as secret as a password. [values.yaml](../../deploy/helm/kumoren/values.yaml) explains every key, and what to add for a registry with a password.

```sh run=kubernetes
kubectl create namespace "$NAMESPACE"
kubectl label namespace "$NAMESPACE" pod-security.kubernetes.io/enforce=restricted

(
  umask 077
  cat > kumoren.env <<EOF
DATABASE_URL=$DATABASE_URL
KUMOREN_TOKEN=$(openssl rand -hex 32)
KUMOREN_ENGINE_TOKEN=$(openssl rand -hex 32)
KUMOREN_TURN_KEY=$(openssl rand -hex 32)
LAUNCHER_TOKEN=$(openssl rand -hex 32)
KUMOREN_MCP_SECRET=$(openssl rand -hex 32)
KUMOREN_MCP_SESSION_KEY=$(openssl rand -hex 32)
KUMOREN_S3_URL=$KUMOREN_S3_URL
KUMOREN_S3_REGION=$KUMOREN_S3_REGION
KUMOREN_S3_BUCKET=$KUMOREN_S3_BUCKET
KUMOREN_S3_ACCESS_KEY=$KUMOREN_S3_ACCESS_KEY
KUMOREN_S3_SECRET_KEY=$KUMOREN_S3_SECRET_KEY
KUMOREN_MODEL_URL=$KUMOREN_MODEL_URL
KUMOREN_MODEL_KEY=$KUMOREN_MODEL_KEY
KUMOREN_MODEL=$KUMOREN_MODEL
KUMOREN_MODEL_PROFILE=free
KUMOREN_MODEL_TIMEOUT_SECONDS=120
KUMOREN_PRICE_VERSION=1
KUMOREN_INPUT_PRICE=$KUMOREN_INPUT_PRICE
KUMOREN_OUTPUT_PRICE=$KUMOREN_OUTPUT_PRICE
KUMOREN_CONTEXT_TOKENS=$KUMOREN_CONTEXT_TOKENS
KUMOREN_MAX_OUTPUT_TOKENS=$KUMOREN_MAX_OUTPUT_TOKENS
KUMOREN_BUDGET_MICRO=$KUMOREN_BUDGET_MICRO
KUMOREN_TURN_LIMIT_MICRO=$KUMOREN_TURN_LIMIT_MICRO
KUMOREN_TURN_REQUEST_LIMIT=40
EOF
)
kubectl --namespace "$NAMESPACE" create secret generic kumoren --from-env-file=kumoren.env

cat > kumoren.yaml <<EOF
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

Install the [admission policy](../../deploy/dev.example.yaml) of the sandboxes first, then the chart, then check the policy:

```sh run=kubernetes
helm template kumoren deploy/admission --namespace "$NAMESPACE" \
  --kube-version "$(kubectl version -o json | jq -r .serverVersion.gitVersion)" \
  -f deploy/helm/kumoren/values.yaml -f kumoren.yaml | kubectl apply -f -
ready() {
  kubectl get validatingadmissionpolicy "sandbox.$NAMESPACE.kumoren" -o json |
    jq -e '.status.observedGeneration == .metadata.generation
      and (.status.typeChecking.expressionWarnings | length) == 0' >/dev/null
}
for _ in $(seq 30); do ready && break; sleep 2; done
ready
helm upgrade --install kumoren deploy/helm/kumoren --namespace "$NAMESPACE" -f kumoren.yaml --wait --timeout 10m
deploy/admission/check.sh "$(kubectl config current-context)" "$NAMESPACE" kumoren
```

Open a way to the hub in a second terminal:

```sh
kubectl --namespace "$NAMESPACE" port-forward service/kumoren-hub 4000:4000
```

Check it. The message costs one call of the model:

```sh run=check
KUMOREN_URL=http://127.0.0.1:4000 \
  KUMOREN_TOKEN="$(sed -n 's/^KUMOREN_TOKEN=//p' kumoren.env)" deploy/smoke.sh
```

Open <http://127.0.0.1:4000/app/> and sign in with that token. For people of a company, put your ingress with TLS in front of the service `kumoren-hub` and set up [sign-in](operator.md#sign-in).
