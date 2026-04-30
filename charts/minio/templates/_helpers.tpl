{{- define "minio.name" -}}
minio
{{- end }}

{{- define "minio.fullname" -}}
{{ .Release.Name }}-minio
{{- end }}

{{- define "minio.labels" -}}
app.kubernetes.io/name: {{ include "minio.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: object-storage
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}
