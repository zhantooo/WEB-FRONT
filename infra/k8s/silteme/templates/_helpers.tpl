{{- define "silteme.labels" -}}
app.kubernetes.io/part-of: silteme
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Values.image.tag | quote }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
silteme.kz/env: {{ .Values.env }}
{{- end }}

{{- define "silteme.selector" -}}
app.kubernetes.io/name: {{ .component }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end }}

{{- define "silteme.image" -}}
{{- if .root.Values.image.registry -}}
{{ .root.Values.image.registry }}/silteme-{{ .component }}:{{ .root.Values.image.tag }}
{{- else -}}
silteme-{{ .component }}:{{ .root.Values.image.tag }}
{{- end -}}
{{- end }}

{{/* Env shared by api, worker and the migration Job: config map + synced secret. */}}
{{- define "silteme.envFrom" -}}
- configMapRef:
    name: {{ .Release.Name }}-config
- secretRef:
    name: {{ .Release.Name }}-secrets
{{- end }}

{{- define "silteme.spread" -}}
topologySpreadConstraints:
  - maxSkew: 1
    topologyKey: topology.kubernetes.io/zone
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels:
        {{- include "silteme.selector" . | nindent 8 }}
{{- end }}
