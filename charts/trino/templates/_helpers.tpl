{{- define "trino.name" -}}
trino
{{- end }}

{{- define "trino.fullname" -}}
{{ .Release.Name }}-trino
{{- end }}

{{- define "trino.labels" -}}
app.kubernetes.io/name: {{ include "trino.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: query-engine
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "trino.selectorLabels" -}}
app.kubernetes.io/name: {{ include "trino.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "trino.polarisUrl" -}}
{{- .Values.polaris.url | default (printf "http://%s-polaris:8181" .Release.Name) -}}
{{- end }}

{{- define "trino.s3Endpoint" -}}
{{- .Values.s3.endpoint | default (printf "http://%s-minio:9000" .Release.Name) -}}
{{- end }}

{{- define "trino.polarisOAuth2ServerUri" -}}
{{- .Values.polaris.oauth2ServerUri | default (printf "%s/api/catalog/v1/oauth/tokens" (include "trino.polarisUrl" .)) -}}
{{- end }}

{{- define "trino.secretName" -}}
{{- .Values.secretName | default .Values.global.secretName -}}
{{- end }}
