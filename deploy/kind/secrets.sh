# shellcheck shell=sh
# The namespace and new random secrets. up.sh and restore-drill.sh source it; they
# define `kube`.
create_secrets() {
  # In a subshell: restore-drill.sh has a `secret` of its own.
  (
  secret() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
  password="$(secret)"
  garage="$(secret)"
  kube apply -f - <<END
apiVersion: v1
kind: Namespace
metadata:
  name: kumoren
  labels:
    pod-security.kubernetes.io/enforce: restricted
---
apiVersion: v1
kind: Secret
metadata:
  name: postgres
stringData:
  POSTGRES_PASSWORD: $password
---
apiVersion: v1
kind: Secret
metadata:
  name: garage
stringData:
  KEY: $garage
---
apiVersion: v1
kind: Secret
metadata:
  name: kumoren
stringData:
  DATABASE_URL: postgres://kumoren:$password@postgres:5432/kumoren
  KUMOREN_TOKEN: $(secret)
  KUMOREN_ENGINE_TOKEN: $(secret)
  KUMOREN_TURN_KEY: $(secret)
  LAUNCHER_TOKEN: $(secret)
  KUMOREN_S3_URL: "http://garage:3900"
  KUMOREN_S3_REGION: "garage"
  KUMOREN_S3_BUCKET: "kumoren"
  KUMOREN_S3_ACCESS_KEY: "GK6b756d6f72656e2d6761726167652d31"
  KUMOREN_S3_SECRET_KEY: $garage
  KUMOREN_MCP_SECRET: $(secret)
  KUMOREN_MCP_SESSION_KEY: $(secret)
  KUMOREN_MODEL_URL: "http://provider:8080/v1"
  KUMOREN_MODEL_KEY: $(secret)
  KUMOREN_MODEL_TIMEOUT_SECONDS: "30"
  KUMOREN_MODEL: "synthetic-model"
  KUMOREN_MODEL_PROFILE: "guided"
  KUMOREN_PRICE_VERSION: "synthetic-1"
  KUMOREN_INPUT_PRICE: "1000000"
  KUMOREN_OUTPUT_PRICE: "1000000"
  KUMOREN_MAX_OUTPUT_TOKENS: "1000"
  KUMOREN_CONTEXT_TOKENS: "32000"
  KUMOREN_BUDGET_MICRO: "1000000"
  KUMOREN_TURN_LIMIT_MICRO: "100000"
  KUMOREN_TURN_REQUEST_LIMIT: "12"
END
  )
}
