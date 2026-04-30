{{- define "superset.name" -}}
superset
{{- end }}

{{- define "superset.fullname" -}}
{{ .Release.Name }}-superset
{{- end }}

{{- define "superset.labels" -}}
app.kubernetes.io/name: {{ include "superset.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: bi
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "superset.selectorLabels" -}}
app.kubernetes.io/name: {{ include "superset.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "superset.trinoHost" -}}
{{- .Values.trino.host | default (printf "%s-trino" .Release.Name) -}}
{{- end }}

{{- define "superset.secretName" -}}
{{- .Values.secretName | default .Values.global.secretName -}}
{{- end }}

{{- define "superset.postgresqlName" -}}
{{ include "superset.fullname" . }}-postgresql
{{- end }}
