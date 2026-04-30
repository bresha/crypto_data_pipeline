{{- define "polaris.name" -}}
polaris
{{- end }}

{{- define "polaris.fullname" -}}
{{ .Release.Name }}-polaris
{{- end }}

{{- define "polaris.s3Endpoint" -}}
{{- .Values.s3.endpoint | default (printf "http://%s-minio:9000" .Release.Name) -}}
{{- end }}

{{- define "polaris.initName" -}}
{{ include "polaris.fullname" . }}-init
{{- end }}

{{- define "polaris.url" -}}
http://{{ include "polaris.fullname" . }}:{{ .Values.service.apiPort }}
{{- end }}

{{- define "polaris.healthUrl" -}}
http://{{ include "polaris.fullname" . }}:{{ .Values.service.managementPort }}/q/health
{{- end }}

{{- define "polaris.labels" -}}
app.kubernetes.io/name: {{ include "polaris.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: iceberg-catalog
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}
