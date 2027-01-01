{{- $s := .Values.launcher.sandbox -}}
{{- $name := printf "sandbox.%s.%s" .Release.Namespace .Release.Name -}}
{{- $secrets := list -}}
{{- range $s.imagePullSecrets }}{{ $secrets = append $secrets .name }}{{ end -}}
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicy
metadata:
  name: {{ $name }}
spec:
  failurePolicy: Fail
  matchConstraints:
    resourceRules:
      - apiGroups: [""]
        apiVersions: [v1]
        operations: [CREATE]
        resources: [pods]
  matchConditions:
    - name: launcher
      expression: >-
        request.namespace == {{ .Release.Namespace | mustToJson }} &&
        request.userInfo.username == "system:serviceaccount:{{ .Release.Namespace }}:{{ .Release.Name }}-launcher"
  variables:
    - {name: p, expression: object.spec}
    - {name: c, expression: 'variables.p.containers[0]'}
    - {name: podSecurity, expression: variables.p.securityContext}
    - {name: security, expression: variables.c.securityContext}
    - {name: mount, expression: 'variables.c.volumeMounts[0]'}
    - {name: temporary, expression: 'variables.c.volumeMounts[1]'}
    - {name: limits, expression: variables.c.resources.limits}
  validations:
    - message: sandbox identity
      expression: >-
        has(object.metadata.labels) && object.metadata.labels.all(k,
          k in ['kumonren.dev/sandbox', 'kumonren.dev/image', 'kumonren.dev/size']) &&
        'kumonren.dev/sandbox' in object.metadata.labels &&
        object.metadata.name == 'sandbox-' + object.metadata.labels['kumonren.dev/sandbox'] &&
        object.metadata.name.matches('^sandbox-[a-z0-9]([a-z0-9-]{0,38}[a-z0-9])?$') &&
        !has(object.metadata.annotations) && variables.p.serviceAccountName == 'default' &&
        has(variables.p.automountServiceAccountToken) && !variables.p.automountServiceAccountToken &&
        !variables.p.enableServiceLinks && variables.p.restartPolicy == 'Never' &&
        !has(variables.p.activeDeadlineSeconds) && variables.p.terminationGracePeriodSeconds == 1
    - message: sandbox container
      expression: >-
        size(variables.p.containers) == 1 && !has(variables.p.initContainers) &&
        !has(variables.p.ephemeralContainers) && variables.c.name == 'sandbox' &&
        (has(object.metadata.labels) && 'kumonren.dev/image' in object.metadata.labels ?
          false{{ range $name, $image := $s.images }} ||
          (object.metadata.labels['kumonren.dev/image'] == {{ $name | mustToJson }} && variables.c.image == {{ $image | mustToJson }}){{ end }} :
          variables.c.image == {{ .Values.images.sandbox | mustToJson }}) &&
        variables.c.imagePullPolicy == {{ $s.imagePullPolicy | mustToJson }} &&
        variables.c.command == ["bash", "-c", "trap 'exit 0' TERM; sleep infinity & wait"] &&
        variables.c.terminationMessagePath == '/root/termination-log' &&
        !has(variables.c.args) && !has(variables.c.env) && !has(variables.c.envFrom) &&
        !has(variables.c.stdin) && !has(variables.c.tty) && !has(variables.c.lifecycle) && !has(variables.c.workingDir) &&
        !has(variables.c.livenessProbe) && !has(variables.c.readinessProbe) && !has(variables.c.startupProbe)
    - message: sandbox privileges
      expression: >-
        variables.podSecurity.runAsNonRoot && variables.podSecurity.runAsUser == 10001 &&
        variables.podSecurity.runAsGroup == 10001 && variables.podSecurity.fsGroup == 10001 &&
        variables.podSecurity.fsGroupChangePolicy == 'OnRootMismatch' &&
        variables.podSecurity.seccompProfile.type == 'RuntimeDefault' &&
        !has(variables.podSecurity.sysctls) && !has(variables.podSecurity.supplementalGroups) &&
        !has(variables.podSecurity.seLinuxOptions) && !has(variables.podSecurity.windowsOptions) &&
        !has(variables.podSecurity.appArmorProfile) &&
        !has(variables.security.runAsUser) && !has(variables.security.runAsGroup) &&
        !has(variables.security.runAsNonRoot) && !has(variables.security.seccompProfile) &&
        !has(variables.security.privileged) && !has(variables.security.procMount) &&
        !has(variables.security.seLinuxOptions) && !has(variables.security.windowsOptions) &&
        !has(variables.security.appArmorProfile) && has(variables.security.readOnlyRootFilesystem) &&
        variables.security.readOnlyRootFilesystem && has(variables.security.allowPrivilegeEscalation) &&
        !variables.security.allowPrivilegeEscalation &&
        variables.security.capabilities.drop == ['ALL'] && !has(variables.security.capabilities.add)
    - message: sandbox runtime
      expression: >-
        {{ with $s.runtimeClassName }}has(variables.p.runtimeClassName) && variables.p.runtimeClassName == {{ . | mustToJson }}{{ else }}!has(variables.p.runtimeClassName){{ end }}
    - message: sandbox resources
      expression: >-
        !has(variables.p.resources) && !has(variables.p.resourceClaims) && !has(variables.c.resources.claims) &&
        size(variables.limits) == 3 &&
        (has(object.metadata.labels) && 'kumonren.dev/size' in object.metadata.labels ?
          false{{ range $name, $size := $s.sizes }} ||
          (object.metadata.labels['kumonren.dev/size'] == {{ $name | mustToJson }} && variables.limits.cpu == '{{ $size.cpus }}' &&
           quantity(variables.limits.memory) == quantity('{{ $size.memoryMb }}Mi')){{ end }} :
          variables.limits.cpu == '{{ $s.cpus }}' &&
          quantity(variables.limits.memory) == quantity('{{ $s.memoryMb }}Mi')) &&
        variables.limits['ephemeral-storage'] == '2Gi' &&
        variables.c.resources.requests.cpu == '100m' &&
        variables.c.resources.requests.memory == variables.limits.memory &&
        variables.c.resources.requests['ephemeral-storage'] == '2Gi' && size(variables.c.resources.requests) == 3
    - message: sandbox disk
      expression: >-
        size(variables.p.volumes) == 2 && variables.p.volumes[0].name == 'files' &&
        has(variables.p.volumes[0].persistentVolumeClaim) &&
        variables.p.volumes[0].persistentVolumeClaim.claimName == object.metadata.name &&
        !has(variables.p.volumes[0].persistentVolumeClaim.readOnly) && !has(variables.mount.readOnly) &&
        variables.p.volumes[1].name == 'temporary' && has(variables.p.volumes[1].emptyDir) &&
        !has(variables.p.volumes[1].emptyDir.medium) && !has(variables.p.volumes[1].emptyDir.sizeLimit) &&
        size(variables.c.volumeMounts) == 2 && variables.mount.name == 'files' &&
        variables.mount.mountPath == '/sandbox' && !has(variables.mount.subPath) &&
        !has(variables.mount.subPathExpr) && !has(variables.mount.mountPropagation) && !has(variables.c.volumeDevices) &&
        variables.temporary.name == 'temporary' && variables.temporary.mountPath == '/tmp' &&
        !has(variables.temporary.readOnly) && !has(variables.temporary.subPath) &&
        !has(variables.temporary.subPathExpr) && !has(variables.temporary.mountPropagation)
    - message: sandbox network
      expression: >-
        !has(variables.p.hostNetwork) && !has(variables.p.hostPID) && !has(variables.p.hostIPC) &&
        !has(variables.p.shareProcessNamespace) && !has(variables.p.hostAliases) &&
        !has(variables.p.os) && !has(variables.p.hostname) && !has(variables.p.subdomain) && !has(variables.c.ports) &&
        variables.p.dnsPolicy == 'ClusterFirst' && !has(variables.p.dnsConfig)
    - message: sandbox placement
      expression: >-
        !has(variables.p.schedulingGates) && !has(variables.p.nodeName) && !has(variables.p.affinity) && !has(variables.p.priorityClassName) &&
        !has(variables.p.topologySpreadConstraints) && variables.p.schedulerName == 'default-scheduler' &&
        {{ if $s.nodeSelector }}variables.p.nodeSelector == {{ $s.nodeSelector | mustToJson }}{{ else }}!has(variables.p.nodeSelector){{ end }} &&
        (!has(variables.p.tolerations) || variables.p.tolerations.all(t,
          has(t.key) && has(t.effect) && ((t.key in ['node.kubernetes.io/not-ready','node.kubernetes.io/unreachable'] &&
           t.effect == 'NoExecute' && t.operator == 'Exists' && t.tolerationSeconds == 300)
          {{- range $t := $s.tolerations }}
          || (t.key == {{ $t.key | mustToJson }} && t.effect == {{ $t.effect | mustToJson }} &&
              t.operator == {{ default "Equal" $t.operator | mustToJson }} && !has(t.tolerationSeconds) &&
              {{ if $t.value }}t.value == {{ $t.value | mustToJson }}{{ else }}!has(t.value){{ end }})
          {{- end }}
        )))
    - message: sandbox registry
      expression: >-
        {{ if $s.imagePullSecrets }}variables.p.imagePullSecrets.map(s, s.name) == {{ $secrets | mustToJson }}{{ else }}!has(variables.p.imagePullSecrets){{ end }}
---
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicyBinding
metadata:
  name: {{ $name }}
spec:
  policyName: {{ $name }}
  validationActions: [Deny]
  matchResources:
    namespaceSelector:
      matchLabels:
        kubernetes.io/metadata.name: {{ .Release.Namespace | quote }}
---
{{- /* The policy above limits what the launcher creates. This one limits what it
   reaches: its Role cannot name pods by a pattern, and the hub runs in the same
   namespace. */}}
{{- if or (eq .Release.Name "sandbox") (hasPrefix "sandbox-" .Release.Name) }}
{{- fail "a release may not be named sandbox: the launcher could not be told from its sandboxes" }}
{{- end }}
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicy
metadata:
  name: {{ $name }}.reach
spec:
  failurePolicy: Fail
  matchConstraints:
    resourceRules:
      - apiGroups: [""]
        apiVersions: [v1]
        operations: [CONNECT]
        resources: [pods/exec]
      - apiGroups: [""]
        apiVersions: [v1]
        operations: [DELETE]
        resources: [pods, persistentvolumeclaims]
      - apiGroups: [""]
        apiVersions: [v1]
        operations: [UPDATE]
        resources: [pods]
  matchConditions:
    - name: launcher
      expression: >-
        request.namespace == {{ .Release.Namespace | mustToJson }} &&
        request.userInfo.username == "system:serviceaccount:{{ .Release.Namespace }}:{{ .Release.Name }}-launcher"
  validations:
    - message: only sandboxes
      expression: >-
        request.operation == 'UPDATE' || request.name.startsWith('sandbox-')
    # Of several launchers, the one that works is marked for the Service.
    - message: only the mark of a launcher
      expression: >-
        request.operation != 'UPDATE' ||
        (has(oldObject.metadata.labels) &&
        'app.kubernetes.io/instance' in oldObject.metadata.labels &&
        oldObject.metadata.labels['app.kubernetes.io/instance'] == {{ .Release.Name | mustToJson }} &&
        'app.kubernetes.io/component' in oldObject.metadata.labels &&
        oldObject.metadata.labels['app.kubernetes.io/component'] == 'launcher' &&
        object.spec == oldObject.spec &&
        object.metadata.labels.all(k, k == 'kumonren.dev/active' ||
          (k in oldObject.metadata.labels && oldObject.metadata.labels[k] == object.metadata.labels[k])) &&
        oldObject.metadata.labels.all(k, k == 'kumonren.dev/active' || k in object.metadata.labels) &&
        has(object.metadata.annotations) == has(oldObject.metadata.annotations) &&
        (!has(object.metadata.annotations) || object.metadata.annotations == oldObject.metadata.annotations) &&
        has(object.metadata.ownerReferences) == has(oldObject.metadata.ownerReferences) &&
        (!has(object.metadata.ownerReferences) || object.metadata.ownerReferences == oldObject.metadata.ownerReferences) &&
        has(object.metadata.finalizers) == has(oldObject.metadata.finalizers) &&
        (!has(object.metadata.finalizers) || object.metadata.finalizers == oldObject.metadata.finalizers) &&
        has(object.metadata.generateName) == has(oldObject.metadata.generateName) &&
        (!has(object.metadata.generateName) || object.metadata.generateName == oldObject.metadata.generateName))
---
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicyBinding
metadata:
  name: {{ $name }}.reach
spec:
  policyName: {{ $name }}.reach
  validationActions: [Deny]
  matchResources:
    namespaceSelector:
      matchLabels:
        kubernetes.io/metadata.name: {{ .Release.Namespace | quote }}
