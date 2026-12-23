#!/bin/bash
# Only on the disposable, single-node cluster from up.sh. Destroy it afterwards.
set -euo pipefail
cd "$(dirname "$0")/../.."
k() { kubectl --context kind-kumoren -n kumoren "$@"; }
node=$(k get nodes -o json | jq -er 'select(.items|length==1) | .items[0].metadata.name')
[[ $node == kumoren*-control-plane && $(docker inspect -f '{{index .Config.Labels "io.x-k8s.kind.role"}}' "$node") == control-plane ]]
d=$(mktemp -d)
id="private-$(openssl rand -hex 6)"
registry=127.0.0.1:15000
image=$registry/sandbox:$id
cleanup() {
  if [[ -n ${pid:-} ]]; then kill "$pid" || true; fi
  docker rm -fv "$id" >/dev/null 2>&1 || true
  docker volume rm "$id" >/dev/null || true
  docker image rm "$image" >/dev/null || true
  rm -rf "$d"
}
trap cleanup EXIT
helm get values kumoren --kube-context kind-kumoren -n kumoren -o json >"$d/base"
base=$(jq -er .images.sandbox "$d/base")
# Not in /tmp: a volume covers it. Only root may write elsewhere in the image.
printf 'FROM %s\nUSER root\nRUN printf %s > /usr/local/proof\nUSER 10001:10001\n' "$base" "$id" | docker build -q -t "$image" -
openssl rand -hex 24 >"$d/key"
docker run --rm -i httpd:2-alpine htpasswd -Bni reader <"$d/key" >"$d/users"
serve() {
  docker run -d --name "$id" "$@" -v "$id:/var/lib/registry" -v "$d/users:/users:ro" \
    -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=test -e REGISTRY_AUTH_HTPASSWD_PATH=/users registry:2
}
serve -p "$registry:5000"
sleep 2
docker --config "$d" login "$registry" -u reader --password-stdin <"$d/key"
docker --config "$d" push "$image"
docker rm -f "$id"
serve --network "container:$node" -e REGISTRY_HTTP_ADDR="$registry"
docker exec "$node" crictl images -o json | jq -e --arg img "$image" 'all(.images[]; (.repoTags | index($img)) == null)'
k label node "$node" kumoren.dev/pool="$id"
cat >"$d/override" <<END
images:
  sandbox: $image
launcher:
  sandbox:
    nodeSelector: {kumoren.dev/pool: $id}
    tolerations: [{key: kumoren.dev/pool, operator: Equal, value: $id, effect: NoSchedule}]
    imagePullSecrets: [{name: $id}]
    imagePullPolicy: Always
END
values=(-n kumoren -f deploy/helm/kumoren/values.yaml -f "$d/base" -f "$d/override")
version=$(k version -o json | jq -er .serverVersion.gitVersion)
helm template kumoren deploy/admission --kube-version "$version" "${values[@]}" | k apply -f -
helm upgrade kumoren deploy/helm/kumoren --kube-context kind-kumoren --wait "${values[@]}"
deploy/admission/check.sh kind-kumoren kumoren kumoren
k port-forward service/kumoren-launcher 14101:4100 >/dev/null & pid=$!
sleep 2
k get secret kumoren -o go-template='authorization: Bearer {{.data.LAUNCHER_TOKEN | base64decode}}' >"$d/header"
start() { curl -fsS -m 120 -X PUT -H @"$d/header" "http://127.0.0.1:14101/v1/sandboxes/$id"; }
start & first=$!
pod=sandbox-$id
for _ in {1..60}; do
  if k get pod "$pod" -o json 2>/dev/null | jq -e '.status.containerStatuses[0].state.waiting.message | test("401|unauthorized|no basic auth credentials";"i")' 2>/dev/null; then break; fi
  sleep 1
done
k get events --field-selector involvedObject.name="$pod" -o json | jq -e --arg img "$image" 'any(.items[]; (.message|contains($img)) and (.message|test("401|unauthorized|no basic auth credentials";"i")))'
echo 'ok: registry refused anonymous pull'
wait "$first" || true
# Bind the volume before tainting: the provisioner also needs a helper pod.
k delete pod "$pod"
k taint node "$node" kumoren.dev/pool="$id":NoSchedule
k create secret generic "$id" --type=kubernetes.io/dockerconfigjson --from-file=.dockerconfigjson="$d/config.json"
start
k wait --for=condition=Ready pod/"$pod" --timeout=90s
k get pod "$pod" -o json | jq -e --arg node "$node" --arg id "$id" '.spec.nodeName==$node and .spec.nodeSelector["kumoren.dev/pool"]==$id and .spec.imagePullSecrets==[{name:$id}] and any(.spec.tolerations[]; .key=="kumoren.dev/pool" and .value==$id and .effect=="NoSchedule")'
[[ $(k exec "$pod" -- cat /usr/local/proof) == "$id" ]]
echo "ok: fresh private image on $node with NoSchedule"
