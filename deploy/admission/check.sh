#!/bin/bash
# CONTEXT NAMESPACE RELEASE. The operator must be able to impersonate the launcher.
set -euo pipefail
context=${1:?} ns=${2:?} release=${3:?}
kube() { kubectl --context "$context" -n "$ns" "$@"; }
policy="sandbox.$ns.$release"
sa="system:serviceaccount:$ns:$release-launcher"
dry() { kube create --dry-run=server -f - --as="$sa"; }
pod=$(kube get deploy "$release-launcher" -o json | jq -ce '
  .spec.template.spec.containers[0].env | map({key:.name,value:.value}) | from_entries as $env |
  ($env.SANDBOX_PLACEMENT | fromjson) as $p | ($env.SANDBOX_MEMORY_MB + "Mi") as $mem |
  {apiVersion:"v1",kind:"Pod",metadata:{name:"sandbox-probe",labels:{"kumonren.dev/sandbox":"probe"}},
   spec:{restartPolicy:"Never",terminationGracePeriodSeconds:1,automountServiceAccountToken:false,
    enableServiceLinks:false,nodeSelector:$p.nodeSelector,tolerations:$p.tolerations,imagePullSecrets:$p.imagePullSecrets,
    securityContext:{runAsNonRoot:true,runAsUser:10001,runAsGroup:10001,fsGroup:10001,fsGroupChangePolicy:"OnRootMismatch",seccompProfile:{type:"RuntimeDefault"}},
    volumes:[{name:"files",persistentVolumeClaim:{claimName:"sandbox-probe"}},{name:"temporary",emptyDir:{}}],
    containers:[{name:"sandbox",image:$env.SANDBOX_IMAGE,imagePullPolicy:$p.imagePullPolicy,
      command:["bash","-c","trap \u0027exit 0\u0027 TERM; sleep infinity & wait"],
      terminationMessagePath:"/root/termination-log",
      securityContext:{readOnlyRootFilesystem:true,allowPrivilegeEscalation:false,capabilities:{drop:["ALL"]}},
      resources:{limits:{cpu:$env.SANDBOX_CPUS,memory:$mem,"ephemeral-storage":"2Gi"},requests:{cpu:"100m",memory:$mem}},
      volumeMounts:[{name:"files",mountPath:"/sandbox"},{name:"temporary",mountPath:"/tmp"}]}]}}
  | if ($p.runtimeClassName // "") == "" then . else .spec.runtimeClassName = $p.runtimeClassName end')
dry <<<"$pod"
# A different subject in the same namespace must be outside the binding.
jq 'del(.metadata.labels)' <<<"$pod" | kube create --dry-run=server -f -
reject() {
  local answer changed
  changed=$(jq -ce "$1" <<<"$pod")
  if answer=$(dry <<<"$changed" 2>&1); then echo "unexpected admission: $1" >&2; exit 1; fi
  [[ $answer == *"ValidatingAdmissionPolicy '$policy'"* && $answer == *"denied request: sandbox $2"* ]] || { echo "$answer" >&2; exit 1; }
  echo "ok: $policy denied $1"
}
reject 'del(.metadata.labels)' identity
# No other runtime: neither the default one in place of the chosen class nor
# another class. A class that schedules would be refused before the policy.
class=$(jq -r '.spec.runtimeClassName // ""' <<<"$pod")
[[ -z $class ]] || reject 'del(.spec.runtimeClassName)' runtime
other=$(kubectl --context "$context" get runtimeclasses.node.k8s.io -o json | jq -r --arg mine "$class" \
  '[.items[] | select(.scheduling == null and .metadata.name != $mine) | .metadata.name][0] // ""')
[[ -z $other ]] || reject ".spec.runtimeClassName=\"$other\"" runtime
reject '.metadata.labels.other="yes"' identity
reject '.spec.automountServiceAccountToken=true' identity
reject '.spec.serviceAccountName="'"$release"'-launcher"' identity
reject '.metadata.labels["kumonren.dev/sandbox"]=("x"*41) | .metadata.name=("sandbox-"+("x"*41)) | .spec.volumes[0].persistentVolumeClaim.claimName=.metadata.name' identity
# Use valid, restricted-compatible changes; earlier gates must not mask the VAP.
reject '.spec.securityContext.fsGroup=1234' privileges
reject '.spec.dnsPolicy="Default"' network
reject '.spec.containers[0].env=[{name:"KEY",valueFrom:{secretKeyRef:{name:"other",key:"x"}}}]' container
reject '.spec.containers+=[(.spec.containers[0] | .name="other")]' container
reject '.spec.containers[0].image="example.invalid/other:1"' container
reject '.spec.containers[0].args=["more"]' container
# A name that the operator does not list opens no other image or limit.
reject '.metadata.labels["kumonren.dev/image"]="unlisted"' container
reject '.metadata.labels["kumonren.dev/size"]="unlisted"' resources
reject '.spec.containers[0].envFrom=[{secretRef:{name:"other"}}]' container
reject 'del(.spec.containers[0].terminationMessagePath)' container
reject '.spec.containers[0].securityContext.runAsUser=1234' privileges
reject '.spec.containers[0].securityContext.readOnlyRootFilesystem=false' privileges
reject 'del(.spec.containers[0].securityContext.readOnlyRootFilesystem)' privileges
reject '.spec.containers[0].resources.limits.cpu="999"' resources
reject '.spec.volumes[0].persistentVolumeClaim.claimName="other"' disk
reject '.spec.volumes+=[{name:"more",secret:{secretName:"other"}}]' disk
reject '.spec.volumes[1].emptyDir.medium="Memory"' disk
reject '.spec.volumes[1]={name:"temporary",secret:{secretName:"other"}}' disk
reject '.spec.containers[0].volumeMounts[0].subPath="x"' disk
reject '.spec.containers[0].volumeMounts[1].mountPath="/usr/local/bin"' disk
reject '.spec.hostAliases=[{ip:"127.0.0.1",hostnames:["other"]}]' network
reject '.spec.nodeName="other"' placement
reject '.spec.tolerations+=[{operator:"Exists"}]' placement
reject '.spec.imagePullSecrets+=[{name:"other"}]' registry
reject '.spec.activeDeadlineSeconds=2' identity
reject '.spec.schedulingGates=[{name:"example.org/wait"}]' placement
reject '.spec.volumes[0].persistentVolumeClaim.readOnly=true' disk
reject '.spec.containers[0].volumeMounts[0].readOnly=true' disk
# What the launcher reaches: its Role names every pod, the policy only sandboxes.
hub=$(kube get pods -l "app.kubernetes.io/instance=$release,app.kubernetes.io/component=hub" \
  -o jsonpath='{.items[0].metadata.name}') || hub=
[[ -n $hub ]] || { echo 'no hub pod to check the reach of the launcher with' >&2; exit 1; }
kept() {
  local answer
  if answer=$(kube "$@" 2>&1); then echo "unexpected: $*" >&2; exit 1; fi
  [[ $answer == *"ValidatingAdmissionPolicy '$policy.reach'"* ]] || { echo "$answer" >&2; exit 1; }
  echo "ok: $policy.reach denied $*"
}
kept delete pod "$hub" --dry-run=server --as="$sa"
kept exec "$hub" --as="$sa" -- true
