# shellcheck shell=bash
# The runtime class of the sandboxes. deploy/kind/smoke.sh sources it after its
# checks of the sandboxes and lends it their functions. The handler of kind
# stands in for that of gVisor or Kata.
for class in kumonren-chosen kumonren-other; do
  kube apply -f - >/dev/null <<END
apiVersion: node.k8s.io/v1
kind: RuntimeClass
metadata: {name: $class}
handler: runc
END
done
runtime() { # CLASS or nothing: the admin policy first, then the launcher
  local values version
  values="$(helm get values kumonren --kube-context kind-kumonren --namespace kumonren -o json |
    jq --arg class "$1" '.launcher.sandbox.runtimeClassName = $class')"
  version="$(kube version -o json | jq -r .serverVersion.gitVersion)"
  helm template kumonren ../admission --namespace kumonren --kube-version "${version#v}" \
    -f ../helm/kumonren/values.yaml -f - <<<"$values" | kube apply -f - >/dev/null
  set_launcher_value --set "launcher.sandbox.runtimeClassName=$1"
}
runtime kumonren-chosen
../admission/check.sh kind-kumonren kumonren kumonren
classed="classed-$(date +%s)"
inside() { run "$classed" 30 "$1" | sed 's/ 200$//' | jq -r .output; }
expect "start under the chosen class" ' 204' "$(start "$classed")"
expect "the pod has the class" kumonren-chosen \
  "$(kube get pod "sandbox-$classed" -o 'jsonpath={.spec.runtimeClassName}')"
expect "a write to its directory" yes "$(inside 'touch ~/kept && echo yes')"
# Anyone may write /var/tmp of the image, were its root not read-only.
expect "a denied write" no "$(inside 'touch /var/tmp/denied 2>/dev/null && echo yes || echo no')"
# Another pod reaches this address, as checked above.
expect "a denied connection" no \
  "$(inside "curl -ksS -m 4 -o /dev/null --noproxy '*' $hub 2>/dev/null && echo yes || echo no")"
expect "a denied host" no \
  "$(inside 'curl -ksS -m 4 -o /dev/null https://example.com/ 2>/dev/null && echo yes || echo no')"
expect "remove the sandbox of the class" ' 204' "$(api DELETE "$classed")"
runtime ""
