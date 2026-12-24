{{- define "kumoren.labels" -}}
app.kubernetes.io/name: kumoren
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "kumoren.hub" -}}
app.kubernetes.io/name: kumoren
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: hub
{{- end }}

{{- define "kumoren.engine" -}}
app.kubernetes.io/name: kumoren
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: engine
{{- end }}

{{- define "kumoren.launcher" -}}
app.kubernetes.io/name: kumoren
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: launcher
{{- end }}

{{- define "kumoren.egress" -}}
app.kubernetes.io/name: kumoren
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: egress
{{- end }}

{{- /* No process of ours runs as root. Whether a pod gets a token of the
Kubernetes API is said next to this include: only the launcher needs one. */ -}}
{{- define "kumoren.pod" -}}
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

{{- define "kumoren.container" -}}
imagePullPolicy: {{ .Values.images.pullPolicy }}
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities: {drop: [ALL]}
{{- end }}

{{- /* The port that the operator reads, on every application of ours. */ -}}
{{- define "kumoren.metricsEnv" -}}
- {name: KUMOREN_METRICS_PORT, value: "9464"}
{{- end }}

{{- define "kumoren.metricsPort" -}}
- {name: metrics, containerPort: 9464}
{{- end }}

{{- define "kumoren.scrape" -}}
{{- if .Values.metrics.annotations }}
annotations:
  prometheus.io/scrape: "true"
  prometheus.io/port: "9464"
  prometheus.io/path: /metrics
{{- end }}
{{- end }}

{{- /* The same container in the Job and in the pod of the hub. */ -}}
{{- define "kumoren.migrate" -}}
- name: migrate
  image: {{ .Values.images.migrate | quote }}
  {{- include "kumoren.container" . | nindent 2 }}
  env:
    - name: DATABASE_URL
      valueFrom:
        secretKeyRef: {name: {{ .Values.secret | quote }}, key: DATABASE_URL}
  resources:
    {{- toYaml .Values.migrate.resources | nindent 4 }}
{{- end }}
