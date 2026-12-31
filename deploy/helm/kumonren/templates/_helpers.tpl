{{- define "kumonren.labels" -}}
app.kubernetes.io/name: kumonren
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "kumonren.hub" -}}
app.kubernetes.io/name: kumonren
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: hub
{{- end }}

{{- define "kumonren.engine" -}}
app.kubernetes.io/name: kumonren
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: engine
{{- end }}

{{- define "kumonren.launcher" -}}
app.kubernetes.io/name: kumonren
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: launcher
{{- end }}

{{- define "kumonren.models" -}}
app.kubernetes.io/name: kumonren
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: models
{{- end }}

{{- /* Not empty when the `private:` hosts have a proxy of their own. A range is
within 10/8, 172.16/12 or 192.168/16, so it holds no loopback or link-local
address and none that a cloud gives its metadata, such as 100.100.100.200. */ -}}
{{- define "kumonren.privateEgress" -}}
{{- $byte := "(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])" -}}
{{- $ten := printf "10([.]%s){3}/([89]|[12][0-9]|3[0-2])" $byte -}}
{{- $middle := printf "172[.](1[6-9]|2[0-9]|3[01])([.]%s){2}/(1[2-9]|2[0-9]|3[0-2])" $byte -}}
{{- $small := printf "192[.]168([.]%s){2}/(1[6-9]|2[0-9]|3[0-2])" $byte -}}
{{- range .Values.egress.privateRanges -}}
{{- if not (regexMatch (printf "^(%s|%s|%s)$" $ten $middle $small) .) -}}
{{- fail (printf "egress.privateRanges: %q is not a range within 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16" .) -}}
{{- end -}}
{{- end -}}
{{- if .Values.egress.privateRanges -}}
{{- range .Values.launcher.hosts -}}
{{- if hasPrefix "private:" . -}}yes{{- end -}}
{{- end -}}
{{- end -}}
{{- end }}

{{- /* The two proxies of the launcher, for what takes a component by its name. */ -}}
{{- define "kumonren.egress" -}}
{{- include "kumonren.component" (list . "egress") }}
{{- end }}

{{- define "kumonren.egress-private" -}}
{{- include "kumonren.component" (list . "egress-private") }}
{{- end }}

{{- /* The labels of a component: (list . "web-search"). */ -}}
{{- define "kumonren.component" -}}
app.kubernetes.io/name: kumonren
app.kubernetes.io/instance: {{ (index . 0).Release.Name }}
app.kubernetes.io/component: {{ index . 1 }}
{{- end }}

{{- /* What a proxy to the outside must never reach, in a NetworkPolicy. */ -}}
{{- define "kumonren.privateRanges" -}}
- 0.0.0.0/8
- 10.0.0.0/8
- 100.64.0.0/10
- 127.0.0.0/8
- 169.254.0.0/16
- 172.16.0.0/12
- 192.0.0.0/24
- 192.168.0.0/16
- 198.18.0.0/15
- 224.0.0.0/3
{{- end }}

{{- /* No process of ours runs as root. Whether a pod gets a token of the
Kubernetes API is said next to this include: only the launcher needs one. */ -}}
{{- define "kumonren.pod" -}}
enableServiceLinks: false
securityContext:
  runAsNonRoot: true
  seccompProfile: {type: RuntimeDefault}
{{- with .Values.nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.tolerations }}
tolerations:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.images.pullSecrets }}
imagePullSecrets:
  {{- range . }}
  - name: {{ . | quote }}
  {{- end }}
{{- end }}
{{- end }}

{{- /* Several pods of a component go to different nodes where there are some:
(list . "hub"). */ -}}
{{- define "kumonren.spread" -}}
topologySpreadConstraints:
  - maxSkew: 1
    topologyKey: kubernetes.io/hostname
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels:
        {{- include (printf "kumonren.%s" (index . 1)) (index . 0) | nindent 8 }}
    matchLabelKeys: [pod-template-hash]
{{- end }}

{{- define "kumonren.container" -}}
imagePullPolicy: {{ .Values.images.pullPolicy }}
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities: {drop: [ALL]}
{{- end }}

{{- /* The port that the operator reads, on every application of ours. */ -}}
{{- define "kumonren.metricsEnv" -}}
- {name: KUMONREN_METRICS_PORT, value: "9464"}
{{- end }}

{{- define "kumonren.metricsPort" -}}
- {name: metrics, containerPort: 9464}
{{- end }}

{{- define "kumonren.scrape" -}}
{{- if .Values.metrics.annotations }}
annotations:
  prometheus.io/scrape: "true"
  prometheus.io/port: "9464"
  prometheus.io/path: /metrics
{{- end }}
{{- end }}

{{- /* How a component signs in to the secret store: (list . "engine"). role: as its
service account; token: with the token in a Secret; empty: it does not. */ -}}
{{- define "kumonren.vaultWay" -}}
{{- $vault := (index . 0).Values.vault | default dict -}}
{{- $name := index . 1 -}}
{{- if $vault.address -}}
{{- if (index $vault $name | default dict).role -}}
role
{{- else if and $vault.tokenSecret (has $name (list "hub" "migrate")) -}}
token
{{- end -}}
{{- end -}}
{{- end }}

{{- /* The Job of the migrations without a role of its own signs in as the hub, as
the migrations in the pod of the hub do. A restore renders the Job either way. */ -}}
{{- define "kumonren.vaultMigrateAs" -}}
{{- $vault := .Values.vault | default dict -}}
{{- if and (not ($vault.migrate | default dict).role) ($vault.hub | default dict).role -}}hub{{- else -}}migrate{{- end -}}
{{- end }}

{{- define "kumonren.vaultEnv" -}}
{{- $vault := (index . 0).Values.vault | default dict -}}
{{- $way := include "kumonren.vaultWay" . -}}
{{- if $way -}}
- {name: KUMONREN_VAULT_ADDR, value: {{ $vault.address | quote }}}
- {name: KUMONREN_VAULT_TOKEN_FILE, value: /vault/token}
{{- if eq $way "role" }}
- {name: KUMONREN_VAULT_ROLE, value: {{ (index $vault (index . 1)).role | quote }}}
- {name: KUMONREN_VAULT_AUTH_PATH, value: {{ $vault.authPath | default "kubernetes" | quote }}}
{{- end }}
{{- if $vault.authorities }}
- {name: KUMONREN_VAULT_AUTHORITIES, value: /vault-authorities/ca.crt}
{{- end }}
{{- end -}}
{{- end }}

{{- define "kumonren.vaultMounts" -}}
{{- if include "kumonren.vaultWay" . -}}
- {name: vault-token, mountPath: /vault, readOnly: true}
{{- if (index . 0).Values.vault.authorities }}
- {name: vault-authorities, mountPath: /vault-authorities, readOnly: true}
{{- end }}
{{- end -}}
{{- end }}

{{- define "kumonren.vaultVolumes" -}}
{{- $vault := (index . 0).Values.vault | default dict -}}
{{- $way := include "kumonren.vaultWay" . -}}
{{- if $way -}}
- name: vault-token
  {{- if eq $way "role" }}
  projected:
    sources:
      - serviceAccountToken:
          path: token
          expirationSeconds: 600
          {{- with $vault.audience }}
          audience: {{ . | quote }}
          {{- end }}
  {{- else }}
  secret: {secretName: {{ $vault.tokenSecret | quote }}}
  {{- end }}
{{- with $vault.authorities }}
- name: vault-authorities
  configMap: {name: {{ . | quote }}}
{{- end }}
{{- end -}}
{{- end }}

{{- define "kumonren.vaultAccount" -}}
{{- if eq (include "kumonren.vaultWay" .) "role" -}}
serviceAccountName: {{ required (printf "vault.%s.serviceAccount names the service account of the role" (index . 1)) (index (index . 0).Values.vault (index . 1)).serviceAccount | quote }}
{{- end -}}
{{- end }}

{{- /* The image of the migrations cannot ask the secret store, so the hub does and
leaves the address in memory: (list . "migrate"), or "hub" in the pod of the hub. */ -}}
{{- define "kumonren.databaseUrl" -}}
- name: database-url
  image: {{ (index . 0).Values.images.hub | quote }}
  {{- include "kumonren.container" (index . 0) | nindent 2 }}
  command: [sh, -ec, "/app/entrypoint.sh run settings DATABASE_URL > /database/url"]
  env:
    - name: DATABASE_URL
      valueFrom:
        secretKeyRef: {name: {{ (index . 0).Values.secret | quote }}, key: DATABASE_URL}
    {{- include "kumonren.vaultEnv" . | nindent 4 }}
  volumeMounts:
    - {name: database-url, mountPath: /database}
    {{- include "kumonren.vaultMounts" . | nindent 4 }}
  resources:
    {{- toYaml (index . 0).Values.migrate.resources | nindent 4 }}
{{- end }}

{{- /* The same container in the Job and in the pod of the hub: (list . "migrate") or
(list . "hub"). */ -}}
{{- define "kumonren.migrate" -}}
- name: migrate
  image: {{ (index . 0).Values.images.migrate | quote }}
  {{- include "kumonren.container" (index . 0) | nindent 2 }}
  env:
    {{- if include "kumonren.vaultWay" . }}
    - {name: DATABASE_URL_FILE, value: /database/url}
  volumeMounts:
    - {name: database-url, mountPath: /database, readOnly: true}
    {{- else }}
    - name: DATABASE_URL
      valueFrom:
        secretKeyRef: {name: {{ (index . 0).Values.secret | quote }}, key: DATABASE_URL}
    {{- end }}
  resources:
    {{- toYaml (index . 0).Values.migrate.resources | nindent 4 }}
{{- end }}

{{/* The launcher runs what these lists name, and the hub checks agent files. */}}
{{- define "kumonren.offered" -}}
{{- $images := list -}}
{{- range $name, $image := .Values.launcher.sandbox.images }}{{ $images = append $images (printf "%s=%s" $name $image) }}{{ end -}}
{{- $sizes := list -}}
{{- range $name, $size := .Values.launcher.sandbox.sizes }}{{ $sizes = append $sizes (printf "%s=%d:%d" $name (int $size.cpus) (int $size.memoryMb)) }}{{ end -}}
- {name: SANDBOX_IMAGES, value: {{ join "," $images | quote }}}
- {name: SANDBOX_SIZES, value: {{ join "," $sizes | quote }}}
{{- end -}}
